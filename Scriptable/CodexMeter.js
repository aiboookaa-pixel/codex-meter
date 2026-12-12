// Variables used by Scriptable.
// These must be at the very top of the file. Do not edit.
// icon-color: yellow; icon-glyph: magic;
// Codex Meter for Scriptable
// Reads only CodexMeter/usage.json from Scriptable's iCloud Documents folder.
// Widget version 1.9.24 — schema 1; airy quota layout and adaptive pastel flow.

const SCHEMA_VERSION = 1
const DATA_FOLDER = "CodexMeter"
const DATA_FILE = "usage.json"
const CACHE_FILE = "last-valid-usage.json"
const ICLOUD_DOWNLOAD_TIMEOUT_MS = 8000
const RETURN_HOME_SHORTCUT = "Codex Meter 返回桌面"

function isObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value)
}

function validISODate(value) {
  return typeof value === "string" && Number.isFinite(new Date(value).getTime())
}

function validateWindow(value, fieldName) {
  if (value === null) return null
  if (!isObject(value)) throw new Error(`${fieldName} must be an object or null`)
  const used = value.usedPercent
  const remaining = value.remainingPercent
  if (!Number.isFinite(used) || !Number.isFinite(remaining) || used < 0 || used > 100 || remaining < 0 || remaining > 100) {
    throw new Error(`${fieldName} percentages are invalid`)
  }
  if (Math.round(used) + Math.round(remaining) !== 100) {
    throw new Error(`${fieldName} percentages are inconsistent`)
  }
  if (value.resetAt !== null && value.resetAt !== undefined && !validISODate(value.resetAt)) {
    throw new Error(`${fieldName}.resetAt is invalid`)
  }
  return {
    usedPercent: Math.round(used),
    remainingPercent: Math.round(remaining),
    resetAt: value.resetAt ?? null,
    syncedAt: validISODate(value.syncedAt) ? value.syncedAt : null,
  }
}

function validateFullReset(gift) {
  if (!isObject(gift)) return null
  const rawCount = gift.availableCount
  const availableCount = Number.isInteger(rawCount) && rawCount >= 0 ? rawCount : null
  if (rawCount != null && availableCount == null) return null
  const cacheFlagValid = gift.detailsAreCached == null || typeof gift.detailsAreCached === "boolean"
  const checkingFlagValid = gift.isCheckingDetails == null || typeof gift.isCheckingDetails === "boolean"
  const dateValid = gift.detailsLastSuccessfulSync == null || validISODate(gift.detailsLastSuccessfulSync)
  const creditsValid = Array.isArray(gift.credits) && gift.credits.every(credit =>
    isObject(credit) && (credit.expiresAt == null || validISODate(credit.expiresAt)))
  const validDetails = cacheFlagValid && checkingFlagValid && dateValid && creditsValid
  return {
    availableCount,
    latestGrantedAt: validISODate(gift.latestGrantedAt) ? gift.latestGrantedAt : null,
    credits: validDetails ? gift.credits : null,
    detailsAreCached: validDetails && gift.detailsAreCached === true,
    isCheckingDetails: gift.isCheckingDetails === true,
    detailsLastSuccessfulSync: validDetails ? (gift.detailsLastSuccessfulSync ?? null) : null,
  }
}

function validateUsage(value) {
  if (!isObject(value)) throw new Error("usage payload must be an object")
  if (value.schemaVersion !== SCHEMA_VERSION) throw new Error("unsupported schemaVersion")
  if (!("fiveHour" in value) || !("weekly" in value)) throw new Error("quota window fields are missing")
  if (!validISODate(value.sourceLastSuccessfulSync)) throw new Error("sourceLastSuccessfulSync is invalid")
  if (!validISODate(value.exportedAt)) throw new Error("exportedAt is invalid")
  if (typeof value.sourceStatus !== "string") throw new Error("sourceStatus is invalid")
  const fullReset = validateFullReset(value.fullReset)
  return {
    schemaVersion: SCHEMA_VERSION,
    fiveHour: validateWindow(value.fiveHour, "fiveHour"),
    weekly: validateWindow(value.weekly, "weekly"),
    sourceLastSuccessfulSync: value.sourceLastSuccessfulSync,
    exportedAt: value.exportedAt,
    sourceStatus: value.sourceStatus,
    fullReset,
    planning: validatePlanning(value.planning),
    lastEarlyRecovery: validateEarlyRecovery(value.lastEarlyRecovery),
  }
}

function validateEarlyRecovery(value) {
  if (!isObject(value)) return null
  const fiveHour = validISODate(value.fiveHour) ? value.fiveHour : null
  const weekly = validISODate(value.weekly) ? value.weekly : null
  return fiveHour || weekly ? { fiveHour, weekly, acrossGap: value.acrossGap === true } : null
}

function earlyRecoveryLabel(usage, compact = false) {
  if (!usage.lastEarlyRecovery) return null
  const values = [['5H', usage.lastEarlyRecovery.fiveHour], ['W', usage.lastEarlyRecovery.weekly]]
    .filter(([, date]) => date != null).sort((a, b) => new Date(b[1]) - new Date(a[1]))
  if (!values.length) return null
  const [latest, previous] = values
  if (usage.lastEarlyRecovery.acrossGap) {
    const kinds = previous && Date.parse(latest[1]) === Date.parse(previous[1]) ? "5H/W" : latest[0]
    return kinds + " 恢复 · " + sourceSyncTime(latest[1]).split(" ")[0] + " 发现"
  }
  if (compact && previous && Date.parse(latest[1]) === Date.parse(previous[1])) {
    return `提前恢复 5H/W ${sourceSyncTime(latest[1])}`
  }
  return `提前恢复 ${values.slice(0, compact ? 1 : 2).map(([name, date]) => `${name} ${sourceSyncTime(date)}`).join(' · ')}`
}

const PLAN_TITLES = {
  balanced: "保持节奏", increase: "可以加量", slowDown: "建议放缓",
  useWindow: "可利用当前窗口", finishWeek: "安排本周收尾",
  waitShort: "短时额度偏低", exhausted: "周额度已用尽", unavailable: "等待最新额度",
}

function validatePlanning(value) {
  // Optional additions must never make an otherwise valid quota snapshot unusable.
  if (!isObject(value) || !Object.prototype.hasOwnProperty.call(PLAN_TITLES, value.state)
      || !validISODate(value.generatedAt)) return null
  if (value.state !== "unavailable" && (!validISODate(value.weeklyReset) || !validISODate(value.shortReset))) return null
  for (const field of ["weeklyBudgetNext24Hours", "shortBudgetNextHour"]) {
    if (value[field] != null && (!Number.isFinite(value[field]) || value[field] < 0 || value[field] > 100)) return null
  }
  return { ...value }
}

function planningLabel(usage, freshness, now = new Date(), medium = false) {
  const plan = usage.planning
  if (!plan) return null // Older Mac versions remain fully usable.
  const age = now.getTime() - new Date(plan.generatedAt).getTime()
  if (plan.state === "unavailable" || freshness.level !== "fresh" || freshness.ageMinutes > 5
      || age < 0 || age > 300000
      || new Date(plan.shortReset) <= now || new Date(plan.weeklyReset) <= now) return "规划 · 等待最新额度"
  const budget = plan.weeklyBudgetNext24Hours
  if (medium && budget != null) return `24 小时建议用量 ${budget.toFixed(1)} 点`
  return `${PLAN_TITLES[plan.state]}${budget == null ? "" : ` · 24h周预算 ${budget.toFixed(1)}点`}`
}

function cachePath(localManager) {
  const folder = localManager.joinPath(localManager.documentsDirectory(), DATA_FOLDER)
  return { folder, file: localManager.joinPath(folder, CACHE_FILE) }
}

function readCachedUsage(localManager) {
  try {
    const paths = cachePath(localManager)
    if (!localManager.fileExists(paths.file)) return null
    return validateUsage(JSON.parse(localManager.readString(paths.file)))
  } catch (_) {
    return null
  }
}

function saveCachedUsage(localManager, usage) {
  try {
    const paths = cachePath(localManager)
    if (!localManager.fileExists(paths.folder)) localManager.createDirectory(paths.folder, true)
    localManager.writeString(paths.file, JSON.stringify(usage))
  } catch (_) {
    // A cache failure must never hide a valid iCloud snapshot.
  }
}

function snapshotIsNewer(candidate, reference) {
  const sourceDifference = new Date(candidate.sourceLastSuccessfulSync).getTime()
    - new Date(reference.sourceLastSuccessfulSync).getTime()
  if (sourceDifference !== 0) return sourceDifference > 0
  // A later export can carry a new offline/connected state for the same data.
  return new Date(candidate.exportedAt).getTime() > new Date(reference.exportedAt).getTime()
}

async function downloadWithDeadline(icloudManager, file, milliseconds) {
  let timer
  try {
    const timeout = new Promise((_, reject) => {
      timer = Timer.schedule(milliseconds, false, () => {
        const error = new Error("iCloud download timed out")
        error.code = "ICLOUD_TIMEOUT"
        reject(error)
      })
    })
    // A native download cannot be cancelled. Only await it here: a late result
    // must never continue into read/parse/cache writes after the deadline.
    await Promise.race([timeout, Promise.resolve().then(() => icloudManager.downloadFileFromiCloud(file))])
  } finally {
    if (timer) timer.invalidate()
  }
}

async function loadUsage(icloudManager, localManager, timeoutMilliseconds = ICLOUD_DOWNLOAD_TIMEOUT_MS) {
  let stage = "icloud"
  try {
    const dataFolder = icloudManager.joinPath(icloudManager.documentsDirectory(), DATA_FOLDER)
    const dataFile = icloudManager.joinPath(dataFolder, DATA_FILE)
    stage = "missing"
    if (!icloudManager.fileExists(dataFile)) throw new Error("missing")
    stage = "download"
    await downloadWithDeadline(icloudManager, dataFile, timeoutMilliseconds)
    stage = "read"
    const content = icloudManager.readString(dataFile)
    stage = "invalid"
    const usage = validateUsage(JSON.parse(content))
    // A foreground or widget run may have saved new data during the download.
    const cached = readCachedUsage(localManager)
    if (cached && snapshotIsNewer(cached, usage)) {
      // iCloud may still expose an earlier version. Never roll valid data back.
      return { usage: cached, isCache: true, error: "lagging" }
    }
    saveCachedUsage(localManager, usage)
    return { usage, isCache: false, error: null }
  } catch (error) {
    const code = error?.code === "ICLOUD_TIMEOUT" ? "timeout"
      : error?.message === "unsupported schemaVersion" ? "schema" : stage
    const cached = readCachedUsage(localManager)
    return { usage: cached, isCache: cached !== null, error: code }
  }
}

function diagnosticMessage(loaded) {
  const reasons = {
    missing: "尚未找到 usage.json。请确认 Mac 已开启 iPhone 同步、选择 Scriptable 文件夹并点击立即同步。",
    download: "iCloud 文件下载失败。请检查 iPhone 网络和 Scriptable 的 iCloud 权限，稍后重试。",
    timeout: "等待 iCloud 下载超时，本次已停止等待。请检查网络后再次运行；这不会强制 Mac 或 iCloud 立即更新。",
    read: "iCloud 文件暂时无法读取，可能尚未同步完成。请稍后再运行。",
    invalid: "额度文件格式不完整或字段无效。请在 Mac 点击立即同步，重新生成有效数据。",
    schema: "额度文件版本不受支持。请更新 CodexMeter 脚本。",
    icloud: "无法访问 Scriptable iCloud 目录。请确认 iCloud Drive 和 Scriptable 的 iCloud 开关已开启。",
    lagging: "iCloud 返回了较旧的快照，正在保留手机上更新的有效缓存。请等待云端同步完成后再点击刷新；刷新不会强制 Mac 或 iCloud 立即更新。",
  }
  return `${reasons[loaded.error] || "同步暂时不可用，请稍后重试。"}\n\n${loaded.isCache ? "正在保留上次有效缓存，不代表实时额度。" : "尚无有效缓存，不会显示虚假额度。"}`
}

function formatAge(minutes) {
  if (minutes < 2) return "刚刚同步"
  if (minutes < 60) return `${Math.floor(minutes)}分钟前同步`
  if (minutes < 120) return `${Math.floor(minutes / 60)}小时前同步`
  if (minutes >= 1440) return `${Math.floor(minutes / 1440)}天前同步`
  return `${Math.floor(minutes / 60)}小时前同步`
}

function sourceSyncTime(value) {
  const date = new Date(value)
  if (!Number.isFinite(date.getTime())) return "时间不可用"
  const pad = number => String(number).padStart(2, "0")
  // Date components use the device's current time zone, including daylight saving.
  return `${date.getMonth() + 1}/${date.getDate()} ${pad(date.getHours())}:${pad(date.getMinutes())}`
}

function freshnessInfo(usage, isCache, now = new Date()) {
  const oldest = [usage.fiveHour?.syncedAt, usage.weekly?.syncedAt]
    .filter(validISODate).reduce((a, b) => Date.parse(a) < Date.parse(b) ? a : b, usage.sourceLastSuccessfulSync)
  const ageMinutes = Math.max(0, (now.getTime() - Date.parse(oldest)) / 60000)
  let level = "fresh"
  let text = formatAge(ageMinutes)
  if (ageMinutes >= 360) {
    level = "expired"
    text = "数据可能已过期"
  } else if (ageMinutes >= 120) {
    level = "stale"
    text = formatAge(ageMinutes)
  } else if (ageMinutes >= 30) {
    level = "aging"
  }

  if (usage.sourceStatus === "refreshing") {
    level = level === "expired" ? level : "updating"
    text = `更新中 · ${text}`
  } else if (usage.sourceStatus === "offline") {
    level = level === "expired" ? level : "stale"
    text = `离线 · ${text}`
  } else if (usage.sourceStatus === "cached") {
    level = level === "expired" ? level : "stale"
    text = `缓存 · ${text}`
  } else if (usage.sourceStatus === "appServerUnavailable") {
    level = level === "expired" ? level : "stale"
    text = `Mac 连接异常 · ${text}`
  } else if (usage.sourceStatus === "codexNotFound") {
    level = level === "expired" ? level : "stale"
    text = `Mac 未找到 ChatGPT · ${text}`
  } else if (usage.sourceStatus === "dataUnavailable") {
    level = level === "expired" ? level : "stale"
    text = `额度暂不可用 · ${text}`
  } else if (usage.sourceStatus !== "connected") {
    level = level === "expired" ? level : "stale"
    text = `状态异常 · ${text}`
  }
  if (isCache && !text.includes("缓存")) {
    level = level === "expired" ? level : "stale"
    text = `缓存 · ${text}`
  }
  if ((level === "stale" || level === "expired") && !text.startsWith("⚠")) {
    text = `⚠ ${text}`
  }
  const statusLabels = {
    connected: "", refreshing: "Mac 更新中", offline: "Mac 离线", cached: "Mac 缓存",
    appServerUnavailable: "Mac 连接异常", codexNotFound: "客户端未找到", dataUnavailable: "额度不可用",
  }
  const sourceLabel = statusLabels[usage.sourceStatus] ?? "状态异常"
  const syncTime = sourceSyncTime(oldest)
  let badge = level === "fresh" ? "正常" : level === "aging" ? "较旧" : "旧数据"
  if (sourceLabel) badge = sourceLabel.replace("Mac ", "")
  if (isCache) badge = "缓存"
  if (level === "expired") badge = "已过期"
  const compactText = level === "expired"
    ? `⚠ 数据可能已过期${sourceLabel ? ` · ${sourceLabel}` : ""}${isCache ? " · 缓存" : ""} · 更新 ${syncTime}`
    : `${level === "stale" ? "⚠ " : ""}${isCache ? "缓存 · " : ""}${sourceLabel ? `${sourceLabel} · ` : ""}更新 ${syncTime}`
  return { ageMinutes, level, text, compactText, badge, syncTime }
}

function absoluteResetLabel(resetAt, now = new Date()) {
  if (!resetAt) return null
  const target = new Date(resetAt)
  if (target.getTime() <= now.getTime()) return null
  const sameDay = target.getFullYear() === now.getFullYear()
    && target.getMonth() === now.getMonth()
    && target.getDate() === now.getDate()
  const formatter = new DateFormatter()
  formatter.locale = "zh_CN"
  formatter.dateFormat = sameDay ? "HH:mm" : "M/d HH:mm"
  return formatter.string(target)
}

function resetDetailLabel(resetAt, now = new Date()) {
  const relative = resetLabel(resetAt, now)
  const absolute = absoluteResetLabel(resetAt, now)
  return absolute ? `${relative} · ${absolute}` : relative
}

function giftCheckInProgress(usage, now) {
  const age = now.getTime() - new Date(usage.exportedAt).getTime()
  return usage.fullReset?.isCheckingDetails === true &&
    usage.sourceStatus === "connected" && age >= 0 && age < 45000
}

function giftDates(gift) {
  return (gift.credits || []).filter(credit => validISODate(credit.expiresAt))
    .map(credit => new Date(credit.expiresAt)).sort((a, b) => a - b)
}

function nextGiftExpiry(gift, now) {
  if (!gift || gift.availableCount === 0) return null
  return giftDates(gift).find(date => date > now) ?? null
}

function giftExpiryLabel(usage, now = new Date()) {
  const gift = usage.fullReset
  if (!gift) return "赠送重置 · 当前不可用"
  if (gift.availableCount === 0) return "赠送重置 · 暂无可用次数"
  const dates = giftDates(gift)
  const checking = giftCheckInProgress(usage, now)
  const prefix = gift.detailsAreCached ? "上次记录 " : ""
  if (!dates.length) return "赠送重置 · " + (checking ? "日期核对中" : prefix + "到期时间未提供")
  const next = dates.find(date => date > now)
  if (!next) return "赠送重置 · " + prefix + "已到期，待更新"
  const formatter = new DateFormatter()
  formatter.locale = "zh_CN"
  formatter.dateFormat = "M/d HH:mm"
  return "赠送重置 · " + prefix + formatter.string(next) + " 到期"
}

function resetRemaining(resetAt, now = new Date()) {
  if (!resetAt) return { expired: false, seconds: null }
  const seconds = Math.floor((new Date(resetAt).getTime() - now.getTime()) / 1000)
  return { expired: seconds <= 0, seconds: Math.max(0, seconds) }
}

function resetLabel(resetAt, now = new Date()) {
  const value = resetRemaining(resetAt, now)
  if (value.seconds === null) return "重置时间不可用"
  if (value.expired) return "等待 Mac 更新"
  const days = Math.floor(value.seconds / 86400)
  const hours = Math.floor((value.seconds % 86400) / 3600)
  const minutes = Math.floor((value.seconds % 3600) / 60)
  if (days > 0) return `${days}天${hours}小时后`
  if (hours > 0) return `${hours}小时${minutes}分后`
  return `${Math.max(1, minutes)}分钟后`
}

function compactResetLabel(resetAt, now = new Date()) {
  const value = resetRemaining(resetAt, now)
  if (value.seconds === null) return "--"
  if (value.expired) return "待更新"
  if (value.seconds < 86400) {
    const hours = Math.floor(value.seconds / 3600)
    const minutes = Math.floor((value.seconds % 3600) / 60)
    return hours > 0 ? `${hours}:${String(minutes).padStart(2, "0")}` : `${Math.max(1, minutes)}分`
  }
  const formatter = new DateFormatter()
  formatter.locale = "zh_CN"
  formatter.dateFormat = "EEE HH:mm"
  return formatter.string(new Date(resetAt))
}

function palette() {
  return {
    background: Color.dynamic(new Color("F1F4FC"), new Color("17283D")),
    card: Color.dynamic(new Color("FFFFFF", 0.44), new Color("FFFFFF", 0.06)),
    primary: Color.dynamic(new Color("18263F"), new Color("EFF5FF")),
    secondary: Color.dynamic(new Color("465875"), new Color("BACAE0")),
    green: Color.dynamic(new Color("087D9F"), new Color("65DDF0")),
    blue: Color.dynamic(new Color("6952C7"), new Color("B9A7FF")),
    warning: Color.dynamic(new Color("895500"), new Color("FFD085")),
    updating: Color.dynamic(new Color("315DAF"), new Color("94C7FF")),
    track: Color.dynamic(new Color("263C5C", 0.12), new Color("DCEAFF", 0.16)),
  }
}

function flowGradient() {
  const gradient = new LinearGradient()
  gradient.colors = [
    Color.dynamic(new Color("FFF0F2"), new Color("292336")),
    Color.dynamic(new Color("F4F0FF"), new Color("252B47")),
    Color.dynamic(new Color("E7F3FF"), new Color("19364D")),
    Color.dynamic(new Color("E8F9F6"), new Color("173C40")),
  ]
  gradient.locations = [0, 0.34, 0.7, 1]
  gradient.startPoint = new Point(0, 0)
  gradient.endPoint = new Point(1, 1)
  return gradient
}

function addText(parent, value, font, color, lineLimit = 1) {
  const text = parent.addText(value)
  text.font = font
  text.textColor = color
  text.lineLimit = lineLimit
  text.minimumScaleFactor = 0.72
  return text
}

function freshnessGlyph(freshness) {
  if (freshness.level === "fresh") return "●"
  if (freshness.level === "updating") return "↻"
  return "⚠"
}

function freshnessColor(freshness, colors, freshColor = colors.secondary) {
  if (freshness.level === "fresh") return freshColor
  if (freshness.level === "updating") return colors.updating
  return colors.warning
}

function addProgress(parent, remainingPercent, width, color, colors) {
  const bar = parent.addStack()
  bar.layoutHorizontally()
  bar.size = new Size(width, 4)
  bar.backgroundColor = colors.track
  bar.cornerRadius = 2
  if (remainingPercent > 0) {
    const fill = bar.addStack()
    fill.size = new Size(Math.max(2, width * remainingPercent / 100), 4)
    fill.backgroundColor = color
    fill.cornerRadius = 2
  }
  bar.addSpacer()
}

function windowLagging(window, now) {
  return !!window?.syncedAt && now - Date.parse(window.syncedAt) >= 30 * 60000
}

function addQuotaColumn(parent, title, window, color, width, colors, now, compact = false) {
  const typeIncrease = !compact && width >= 140 ? 1 : 0
  const amountSize = compact ? 26 : width >= 140 ? 42 : width >= 130 ? 40 : 36
  const column = parent.addStack()
  column.layoutVertically()
  column.size = new Size(width, 0)
  const heading = column.addStack()
  heading.centerAlignContent()
  addText(heading, window && !compact ? `${title}剩余` : title, Font.semiboldSystemFont(compact ? 10 : 12 + typeIncrease), colors.secondary)
  if (window && !compact) {
    heading.addSpacer()
    addText(heading, windowLagging(window, now) ? "待更新" : `已用 ${window.usedPercent}%`, Font.systemFont(10 + typeIncrease), colors.secondary)
  }
  column.addSpacer(2)
  if (!window) {
    addText(column, "--", Font.boldSystemFont(compact ? 26 : 33 + 2 * typeIncrease), colors.secondary)
    column.addSpacer(4)
    addText(column, "当前不可用", Font.systemFont(compact ? 9 : 11), colors.secondary)
    return column
  }
  const muted = resetRemaining(window.resetAt, now).expired || windowLagging(window, now)
  const value = column.addStack()
  value.centerAlignContent()
  const amountFont = compact ? Font.boldSystemFont(amountSize) : Font.semiboldSystemFont(amountSize)
  addText(value, `${window.remainingPercent}%`, amountFont, muted ? colors.secondary : colors.primary)
  if (!compact) value.addSpacer()
  column.addSpacer(3)
  addProgress(column, window.remainingPercent, width, muted ? colors.secondary : color, colors)
  column.addSpacer(compact ? 4 : 3)
  const absolute = absoluteResetLabel(window.resetAt, now)
  if (compact) {
    addText(column, absolute || (resetRemaining(window.resetAt, now).expired ? "待更新" : "时间不可用"), Font.systemFont(9), colors.secondary)
  } else {
    const reset = column.addStack()
    reset.centerAlignContent()
    const today = absolute && new Date(window.resetAt).toDateString() === now.toDateString()
    const tomorrow = new Date(now)
    tomorrow.setDate(now.getDate() + 1)
    const nextDay = absolute && new Date(window.resetAt).toDateString() === tomorrow.toDateString()
    const date = today ? `今天 ${absolute}` : nextDay ? "明天 " + sourceSyncTime(window.resetAt).split(" ")[1] : absolute
    const countdown = resetLabel(window.resetAt, now)
    const size = width < 130 ? 9 : 10 + typeIncrease
    addText(reset, date || countdown, Font.semiboldSystemFont(size), colors.primary)
    if (date) {
      reset.addSpacer()
      addText(reset, countdown, Font.systemFont(size), colors.secondary)
    }
  }
  return column
}

function giftPresentationLabel(usage, now, compact = false) {
  const label = giftExpiryLabel(usage, now)
  if (usage.fullReset?.detailsAreCached) return "赠送重置 · 日期待确认"
  if (usage.fullReset?.availableCount > 0 && giftDates(usage.fullReset).some(date => date <= now)) return "赠送重置 · 次数待核对"
  const count = usage.fullReset && usage.fullReset.availableCount
  if (!(count > 0)) return label
  if (!compact || usage.fullReset.detailsAreCached) return label.replace("赠送重置 · ", `赠送重置 ${count}次 · `)
  const next = giftDates(usage.fullReset).find(date => date > now)
  if (!next) return label.replace("赠送重置 · ", `赠送重置 ${count}次 · `)
  const formatter = new DateFormatter()
  formatter.locale = "zh_CN"
  formatter.dateFormat = "M/d"
  return `赠送重置 ${count}次 · ${formatter.string(next)} 到期`
}

function mediumFooterRow(widget, width) {
  const row = widget.addStack()
  row.layoutHorizontally()
  row.centerAlignContent()
  const left = row.addStack()
  left.size = new Size(width, 0)
  row.addSpacer()
  const right = row.addStack()
  right.size = new Size(width, 0)
  return { left, right }
}

function addFooterText(cell, label, font, color) {
  cell.layoutHorizontally()
  addText(cell, label, font, color)
  // Scriptable centers a lone label in a fixed-width stack on iOS.
  cell.addSpacer()
}

function addMediumGiftExpiry(cell, usage, now, colors, fontSize) {
  if (usage.fullReset?.availableCount > 0 && (usage.fullReset.detailsAreCached || giftCheckInProgress(usage, now))) {
    addFooterText(cell, giftCheckInProgress(usage, now) ? "日期核对中" : "日期待确认", Font.systemFont(fontSize), colors.secondary)
    return
  }
  const next = nextGiftExpiry(usage.fullReset, now)
  if (!next) {
    const status = giftExpiryLabel(usage, now).replace(/^赠送重置 · (上次记录 )?/, "")
    addFooterText(cell, status, Font.systemFont(fontSize), colors.secondary)
    return
  }
  const today = next.toDateString() === now.toDateString()
  const days = (next - now) / 86400000
  const formatter = new DateFormatter()
  formatter.locale = "zh_CN"
  formatter.dateFormat = today ? "HH:mm" : "M/d HH:mm"
  const label = (today ? "今天 " : "最近 ") + formatter.string(next) + " 到期"
  let color = colors.secondary
  if (today) color = Color.dynamic(new Color("A72338"), new Color("FF9DA8"))
  else if (days <= 3) color = Color.dynamic(new Color("984400"), new Color("FFB175"))
  else if (days <= 7) color = colors.warning
  addFooterText(cell, label, Font.semiboldSystemFont(fontSize), color)
}

function makeBaseWidget(useGradient = true) {
  const widget = new ListWidget()
  widget.backgroundColor = useGradient ? palette().background : new Color("000000", 0)
  if (useGradient) widget.backgroundGradient = flowGradient()
  return widget
}

function centeredAccessoryColumn(widget) {
  widget.addSpacer()
  const row = widget.addStack()
  row.addSpacer()
  const column = row.addStack()
  column.layoutVertically()
  column.size = new Size(64, 0)
  row.addSpacer()
  widget.addSpacer()
  return column
}

function addCenteredText(parent, value, font, color) {
  const text = addText(parent, value, font, color)
  text.centerAlignText()
  return text
}

function noDataWidget(family) {
  const colors = palette()
  const widget = makeBaseWidget(!String(family).startsWith("accessory"))
  if (family === "accessoryCircular") {
    widget.addAccessoryWidgetBackground = true
    widget.setPadding(2, 2, 2, 2)
    const stack = centeredAccessoryColumn(widget)
    addCenteredText(stack, "C", Font.boldSystemFont(10), colors.secondary)
    addCenteredText(stack, "--", Font.boldSystemFont(18), colors.primary)
    return widget
  }
  if (family === "accessoryRectangular") {
    widget.addAccessoryWidgetBackground = true
    widget.setPadding(2, 4, 2, 4)
    addText(widget, "Codex Meter", Font.boldSystemFont(10), colors.primary)
    addText(widget, "尚无同步数据", Font.semiboldSystemFont(14), colors.primary)
    addText(widget, "请在 Mac 开启同步", Font.systemFont(9), colors.secondary)
    return widget
  }
  widget.setPadding(14, 14, 14, 14)
  addText(widget, "Codex Meter", Font.boldSystemFont(13), colors.primary)
  widget.addSpacer(5)
  addText(widget, "尚无同步数据", Font.semiboldSystemFont(family === "medium" ? 18 : 14), colors.primary, 2)
  widget.addSpacer(3)
  addText(widget, "请先在 Mac 端开启 iPhone 同步", Font.systemFont(10), colors.secondary, 2)
  return widget
}

// Layout width estimates in points for common iPhone screens. Unknown sizes use a
// conservative width, while the flexible middle gutter still anchors both edges.
function mediumColumnWidth(screen = null) {
  if (!screen && typeof Device !== "undefined") {
    try { screen = Device.screenSize() } catch (_) {}
  }
  const short = screen ? Math.round(Math.min(screen.width, screen.height)) : 0
  const long = screen ? Math.round(Math.max(screen.width, screen.height)) : 0
  const widths = { 568: 292, 667: 321, 736: 348, 780: 329, 812: 329,
    844: 338, 852: 338, 896: 360, 926: 364, 932: 364 }
  const mediumWidth = short > 0 && short < 500 ? (widths[long] || 338) : 338
  return (mediumWidth - 32 - 20) / 2
}

function buildMedium(usage, freshness, now) {
  const colors = palette()
  const widget = makeBaseWidget()
  const columnWidth = mediumColumnWidth()
  const typeIncrease = columnWidth >= 140 ? 1 : 0
  const narrow = columnWidth < 138
  const verticalPadding = narrow ? 4 : 6
  widget.setPadding(verticalPadding, 16, verticalPadding, 16)
  const header = widget.addStack()
  header.centerAlignContent()
  addText(header, "Codex Meter", Font.semiboldSystemFont(13 + typeIncrease), colors.primary)
  header.addSpacer()
  const gift = usage.fullReset
  const nextGift = nextGiftExpiry(gift, now)
  const giftDueToday = nextGift && !giftCheckInProgress(usage, now) && !gift.detailsAreCached && nextGift.toDateString() === now.toDateString()
  const offline = usage.sourceStatus === "offline"
  const planLabel = planningLabel(usage, freshness, now, true)
  const label = offline ? "Mac 离线 · 上次同步" : giftDueToday && freshness.level === "fresh" ? "赠送今天到期" : planLabel
  if (label) {
    const urgency = label === "赠送今天到期"
    const color = urgency ? Color.dynamic(new Color("A72338"), new Color("FF9DA8")) : freshnessColor(freshness, colors)
    addText(header, label, Font.systemFont(10 + typeIncrease), color)
    header.addSpacer(6)
  }
  addText(header, freshnessGlyph(freshness), Font.boldSystemFont(11), freshnessColor(freshness, colors, colors.green))
  // Share spare height between sections so it does not collect above the footer.
  if (narrow) widget.addSpacer(2)
  else widget.addSpacer()
  const quotas = widget.addStack()
  quotas.layoutHorizontally()
  // Align the columns with the header/footer edges; distribute spare width inside.
  addQuotaColumn(quotas, "5 小时", usage.fiveHour, colors.green, columnWidth, colors, now)
  quotas.addSpacer()
  addQuotaColumn(quotas, "每周", usage.weekly, colors.blue, columnWidth, colors, now)
  if (narrow) widget.addSpacer(2)
  else widget.addSpacer()
  const divider = widget.addStack()
  divider.size = new Size(0, 1)
  divider.backgroundColor = colors.track
  divider.addSpacer()
  widget.addSpacer(2)
  const heading = mediumFooterRow(widget, columnWidth)
  const expiredCredit = gift?.availableCount > 0 && giftDates(gift).some(date => date <= now)
  const count = expiredCredit ? " · 待核对" : gift?.availableCount == null ? "" : ` ${gift.availableCount} 次`
  addFooterText(heading.left, "赠送重置" + count, Font.semiboldSystemFont(11 + typeIncrease), colors.primary)
  const recovery = earlyRecoveryLabel(usage, true)
  if (recovery) addFooterText(heading.right, recovery, Font.systemFont(10 + typeIncrease), colors.secondary)
  widget.addSpacer(2)
  const footer = mediumFooterRow(widget, columnWidth)
  addMediumGiftExpiry(footer.left, usage, now, colors, 11 + typeIncrease)
  const offlinePrefix = freshness.level === "expired" ? "已过期 · " : ""
  const footerStatus = offline ? `${offlinePrefix}同步 ${freshness.syncTime}` : freshness.compactText
  addFooterText(footer.right, footerStatus, Font.systemFont(10 + typeIncrease), freshnessColor(freshness, colors))
  return widget
}

function buildSmall(usage, freshness, now) {
  const colors = palette()
  const widget = makeBaseWidget()
  widget.setPadding(11, 12, 10, 12)
  const header = widget.addStack()
  const planLabel = planningLabel(usage, freshness, now)
  addText(header, planLabel ? planLabel.split(" · ")[0] : "CODEX · 剩余", Font.semiboldSystemFont(11), colors.primary)
  header.addSpacer()
  addText(header, freshnessGlyph(freshness), Font.boldSystemFont(10), freshnessColor(freshness, colors, colors.green))
  widget.addSpacer(6)
  const row = widget.addStack()
  addQuotaColumn(row, "5H", usage.fiveHour, colors.green, 58, colors, now, true)
  row.addSpacer()
  addQuotaColumn(row, "每周", usage.weekly, colors.blue, 58, colors, now, true)
  widget.addSpacer()
  addText(widget, giftPresentationLabel(usage, now, true), Font.systemFont(9), colors.secondary)
  const recovery = earlyRecoveryLabel(usage, true)
  if (recovery) addText(widget, recovery, Font.systemFont(8.5), colors.secondary)
  widget.addSpacer(2)
  addText(widget, freshness.compactText, Font.systemFont(8.5), freshnessColor(freshness, colors), 2)
  return widget
}

function buildAccessoryRectangular(usage, freshness, now) {
  const colors = palette()
  const widget = makeBaseWidget(false)
  widget.addAccessoryWidgetBackground = true
  widget.setPadding(2, 4, 2, 4)
  widget.backgroundColor = new Color("000000", 0)
  widget.addSpacer()
  addText(widget, `CODEX · 更新 ${freshness.syncTime}`, Font.boldSystemFont(8), colors.primary)
  const five = usage.fiveHour ? `5H ${usage.fiveHour.remainingPercent}%` : "5H --"
  const week = usage.weekly ? (resetRemaining(usage.weekly.resetAt, now).expired ? "W 待更新" : `W ${usage.weekly.remainingPercent}%`) : "W --"
  addText(widget, `${five} · ${week}`, Font.boldSystemFont(14), colors.primary)
  const reset = usage.fiveHour ? resetDetailLabel(usage.fiveHour.resetAt, now) : "5H 当前不可用"
  const state = freshness.level === "fresh" ? "" : `⚠ ${freshness.badge} · `
  addText(widget, `${state}${reset}`, Font.systemFont(9), freshnessColor(freshness, colors))
  if (usage.fullReset) addText(widget, usage.fullReset.detailsAreCached ? "赠送重置 · 日期待确认" : giftExpiryLabel(usage, now), Font.systemFont(8), colors.secondary)
  widget.addSpacer()
  return widget
}

function buildAccessoryCircular(usage, freshness, parameter, now) {
  const colors = palette()
  const widget = makeBaseWidget(false)
  widget.addAccessoryWidgetBackground = true
  widget.backgroundColor = new Color("000000", 0)
  widget.setPadding(2, 2, 2, 2)
  const wantsWeekly = String(parameter || "").toLowerCase() === "weekly"
  const title = wantsWeekly ? "W" : "5H"
  const window = wantsWeekly ? usage.weekly : usage.fiveHour
  const stack = centeredAccessoryColumn(widget)
  const expiredCycle = window && resetRemaining(window.resetAt, now).expired
  const warning = freshness.level !== "fresh" || expiredCycle
  addCenteredText(stack, `${warning ? "⚠ " : ""}${title}`, Font.boldSystemFont(9), colors.secondary)
  addCenteredText(stack, window ? `${window.remainingPercent}%` : "--", Font.boldSystemFont(17), freshnessColor(freshness, colors, colors.primary))
  if (warning) addCenteredText(stack, expiredCycle ? "待更新" : freshness.badge, Font.systemFont(8), colors.secondary)
  addCenteredText(stack, `更新 ${freshness.syncTime}`, Font.systemFont(7), colors.secondary)
  return widget
}

function rendererName(family) {
  if (family === "medium") return "medium"
  if (family === "accessoryRectangular") return "accessoryRectangular"
  if (family === "accessoryCircular") return "accessoryCircular"
  return "small"
}

function previewMethodName(family) {
  switch (rendererName(family)) {
  case "accessoryRectangular": return "presentAccessoryRectangular"
  case "accessoryCircular": return "presentAccessoryCircular"
  case "small": return "presentSmall"
  default: return "presentMedium"
  }
}

function buildWidget(family, loaded, parameter, now = new Date()) {
  let widget
  if (!loaded.usage) {
    widget = noDataWidget(family)
  } else {
    const selected = String(parameter || "").toLowerCase() === "weekly" ? "weekly" : "fiveHour"
    const source = family === "accessoryCircular" ? { ...loaded.usage, fiveHour: loaded.usage[selected], weekly: null } : loaded.usage
    const fresh = freshnessInfo(source, loaded.isCache, now)
    // A quota-only event does not verify gift dates. Never promote an old
    // detail list just because the quota timestamp advanced.
    const gift = loaded.usage.fullReset
    const checked = gift?.detailsLastSuccessfulSync
    const unverified = loaded.isCache || loaded.usage.sourceStatus !== "connected" ||
      (checked && (now - Date.parse(checked) >= 30 * 60000 || Date.parse(checked) > +now + 60000))
    const display = gift?.availableCount > 0 && unverified
      ? { ...loaded.usage, fullReset: { ...gift, detailsAreCached: true } }
      : loaded.usage
    switch (rendererName(family)) {
    case "medium": widget = buildMedium(display, fresh, now); break
    case "accessoryRectangular": widget = buildAccessoryRectangular(display, fresh, now); break
    case "accessoryCircular": widget = buildAccessoryCircular(display, fresh, parameter, now); break
    default: widget = buildSmall(display, fresh, now)
    }
  }
  // Official Scriptable run URL follows the actual script name, even if renamed.
  // Tapping opens Scriptable and rereads iCloud; it cannot force iOS to redraw.
  const runURL = URLScheme.forRunningScript()
  const displayFamily = rendererName(family)
  const returnHome = (displayFamily === "small" || displayFamily === "medium")
    && String(parameter ?? "").trim() === "return-home"
  widget.url = `${runURL}${runURL.includes("?") ? "&" : "?"}family=${encodeURIComponent(displayFamily)}&window=${encodeURIComponent(String(parameter || ""))}`
  if (returnHome) widget.url += "&returnHome=1"
  return widget
}

function invocationOptions(configuration, parameters) {
  const query = parameters.queryParameters || {}
  return {
    family: !configuration.runsInWidget && query.family
      ? rendererName(query.family) : configuration.widgetFamily || "medium",
    parameter: !configuration.runsInWidget && typeof query.window === "string"
      ? query.window : parameters.widgetParameter,
  }
}

async function main() {
  let icloudManager = null
  let localManager = null
  try { localManager = FileManager.local() } catch (_) {}
  try { icloudManager = FileManager.iCloud() } catch (_) {}
  const loaded = await loadUsage(icloudManager, localManager)
  const tap = args.queryParameters
  if (!config.runsInWidget && tap?.family) {
    // Finish loading and updating the local cache before opening Shortcuts.
    if (tap.returnHome === "1" && (tap.family === "small" || tap.family === "medium")) {
      try {
        Safari.open(`shortcuts://run-shortcut?name=${encodeURIComponent(RETURN_HOME_SHORTCUT)}`)
      } catch (_) {
        // Keep the normal tap completion when app launching is unavailable.
      }
    }
    Script.complete()
    return
  }
  const { family, parameter } = invocationOptions(config, args)
  const widget = buildWidget(family, loaded, parameter)
  // Use the official default policy: no extra 15-minute floor, no polling hack.
  // iOS still determines the actual execution time; this is not realtime push.
  widget.refreshAfterDate = null
  if (config.runsInWidget) {
    Script.setWidget(widget)
  } else {
    if (loaded.error) {
      const alert = new Alert()
      alert.title = "Codex Meter 同步提示"
      alert.message = diagnosticMessage(loaded)
      alert.addAction("查看小组件")
      await alert.presentAlert()
    }
    await widget[previewMethodName(family)]()
  }
  Script.complete()
}

if (typeof FileManager === "undefined" && typeof module !== "undefined" && module.exports) {
  module.exports = {
    mediumColumnWidth,
    validateUsage,
    diagnosticMessage,
    loadUsage,
    freshnessInfo,
    sourceSyncTime,
    earlyRecoveryLabel,
    resetLabel,
    resetDetailLabel,
    giftExpiryLabel,
    rendererName,
    previewMethodName,
    buildWidget,
    invocationOptions,
    planningLabel,
  }
} else {
  await main()
}
