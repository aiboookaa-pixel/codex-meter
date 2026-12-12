const assert = require("assert")
const fs = require("fs")
const path = require("path")
const vm = require("vm")

class Element {
  constructor() { this.children = [] }
  addStack() { const value = new Element(); this.children.push(value); return value }
  addText(value) { const text = { value, centerAlignText() { this.textAlignment = "center" } }; this.children.push(text); return text }
  addSpacer(length) { this.children.push({ spacer: true, length }) }
  layoutHorizontally() { this.direction = "horizontal" }
  layoutVertically() { this.direction = "vertical" }
  centerAlignContent() {}
  setPadding(...padding) { this.padding = padding }
}

global.ListWidget = class extends Element {
  async presentSmall() {}
  async presentMedium() {}
}
global.Color = class {
  constructor(hex, alpha) { this.hex = hex; this.alpha = alpha }
  static dynamic(light, dark) { return { light, dark } }
}
global.Font = {
  systemFont: size => ({ size, weight: "regular" }),
  semiboldSystemFont: size => ({ size, weight: "semibold" }),
  boldSystemFont: size => ({ size, weight: "bold" }),
}
global.Size = class { constructor(width, height) { this.width = width; this.height = height } }
global.LinearGradient = class {}
global.Point = class { constructor(x, y) { this.x = x; this.y = y } }
global.DateFormatter = class {
  string(date) { return date.toISOString().slice(0, 16) }
}
const scriptPath = process.env.CODEXMETER_SCRIPT || path.join(__dirname, "../CodexMeter.js")
const scriptSource = fs.readFileSync(scriptPath, "utf8")
const context = {
  module: { exports: {} },
  console,
  ListWidget: global.ListWidget,
  Color: global.Color,
  Font: global.Font,
  Size: global.Size,
  DateFormatter: global.DateFormatter,
  LinearGradient: global.LinearGradient,
  Point: global.Point,
  URLScheme: { forRunningScript: () => "scriptable:///run?scriptName=My%20Meter" },
}
const activeTimers = new Set()
const timerIntervals = []
context.Timer = {
  schedule(milliseconds, repeats, callback) {
    assert.strictEqual(repeats, false, 'Download deadlines must be one-shot')
    timerIntervals.push(milliseconds)
    const handle = setTimeout(() => { activeTimers.delete(handle); callback() }, milliseconds)
    activeTimers.add(handle)
    return { invalidate() { clearTimeout(handle); activeTimers.delete(handle) } }
  },
}
vm.runInNewContext(`(async () => {\n${scriptSource}\n})()`, context, { filename: scriptPath })
const widget = context.module.exports
const samplePath = path.join(__dirname, "../fixtures/usage.sample.json")
const sample = JSON.parse(fs.readFileSync(samplePath, "utf8"))

class MemoryFileManager {
  constructor(files = {}, downloadError = null) {
    this.files = { ...files }
    this.downloadError = downloadError
  }
  documentsDirectory() { return "/documents" }
  joinPath(left, right) { return `${left}/${right}` }
  fileExists(file) { return Object.prototype.hasOwnProperty.call(this.files, file) }
  async downloadFileFromiCloud() { if (this.downloadError) throw this.downloadError }
  readString(file) { return this.files[file] }
  writeString(file, value) { this.files[file] = value }
  createDirectory(folder) { this.files[folder] = "directory" }
}

function textValues(element) {
  const values = []
  for (const child of element.children || []) {
    if (Object.prototype.hasOwnProperty.call(child, "value")) values.push(child.value)
    else values.push(...textValues(child))
  }
  return values
}

function contrast(a, b) {
  function luminance(hex) {
    const values = hex.match(/../g).map(v => parseInt(v, 16) / 255)
      .map(v => v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4))
    return values[0] * 0.2126 + values[1] * 0.7152 + values[2] * 0.0722
  }
  const x = luminance(a), y = luminance(b)
  return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05)
}

async function run() {
  // Quotas touch both content edges, with only one flexible inner gutter.
  for (const missing of [{}, {fiveHour:null}, {weekly:null}]) {
    const tree = widget.buildWidget('medium', {usage:{...sample,...missing},isCache:false},'',new Date(sample.sourceLastSuccessfulSync))
    const row = tree.children.find(node => node.direction === 'horizontal' && node.children.filter(child => child.size && child.size.height === 0).length === 2)
    assert.ok(row, 'Two full-width quota columns must remain present')
    assert.strictEqual(row.children.length,3,'No outer centering spacers')
    assert.strictEqual(row.children[1].spacer,true)
    assert.strictEqual(row.children[1].length,undefined)
    assert.strictEqual(row.children[0].size.width,row.children[2].size.width)
    assert(row.children[0].size.width>128,'Common iPhone columns use previously empty space')
  }

  for(const [width,height,medium] of [[320,568,292],[375,667,321],[414,736,348],[360,780,329],[375,812,329],[390,844,338],[393,852,338],[414,896,360],[428,926,364],[430,932,364]]) {
    assert.strictEqual(widget.mediumColumnWidth({width,height})*2+52,medium)
    assert.strictEqual(widget.mediumColumnWidth({width:height,height:width}),widget.mediumColumnWidth({width,height}))
  }
  assert.strictEqual(widget.mediumColumnWidth({width:440,height:956}),143)
  assert.strictEqual(widget.mediumColumnWidth(),143)
  context.Device = { screenSize: () => ({width:430,height:932}) }
  assert.strictEqual(widget.mediumColumnWidth(),156)
  context.Device = { screenSize: () => {throw new Error('unavailable')} }
  assert.strictEqual(widget.mediumColumnWidth(),143)
  delete context.Device
  assert.strictEqual(widget.mediumColumnWidth({width:1024,height:1366}),143)


  // Desktop flow backgrounds must not leak into the lock screen.
  const themeNow = new Date(sample.sourceLastSuccessfulSync)
  for (const family of ['small', 'medium', 'accessoryRectangular', 'accessoryCircular']) {
    for (const usage of [sample, { ...sample, sourceStatus: "offline" }, null]) {
      const rendered = widget.buildWidget(family, { usage, isCache: false }, '', themeNow)
      if (family.startsWith('accessory')) {
        assert.strictEqual(rendered.backgroundGradient, undefined)
        assert.strictEqual(rendered.backgroundColor.alpha, 0)
      } else {
        const gradient = rendered.backgroundGradient
        assert.ok(gradient instanceof global.LinearGradient)
        assert.strictEqual(gradient.colors.length, gradient.locations.length)
        assert.ok(gradient.locations.every((v, i, all) => v >= 0 && v <= 1 && (!i || v > all[i - 1])))
        for (const theme of ['light', 'dark']) {
          const texts = []
          function collect(node) {
            for (const child of node.children || []) {
              if (child.value != null) texts.push(child)
              else collect(child)
            }
          }
          collect(rendered)
          // The primary/secondary small text must stay readable at every gradient stop.
          for (const text of texts.filter(t => t.font.size <= 12 && !["●", "↻", "⚠"].includes(t.value))) {
            const color = text.textColor[theme] || text.textColor
            for (const stop of gradient.colors) {
              assert.ok(contrast(color.hex, stop[theme].hex) >= 4.5,
                `${family}/${theme}: low text contrast for ${text.value}`)
            }
          }
        }
      }
    }
  }
  const recoveryData = widget.validateUsage({ ...sample, lastEarlyRecovery: {
    fiveHour: '2026-09-13T20:35:00+08:00', weekly: '2026-09-12T08:20:00+08:00', token: 'discard',
  } })
  assert.strictEqual(recoveryData.lastEarlyRecovery.fiveHour, '2026-09-13T20:35:00+08:00')
  assert.strictEqual('token' in recoveryData.lastEarlyRecovery, false)
  assert.strictEqual(widget.validateUsage(sample).lastEarlyRecovery, null)
  assert.strictEqual(widget.validateUsage({ ...sample, lastEarlyRecovery: { fiveHour: 'bad' } }).lastEarlyRecovery, null)
  const lastRecoveryTime = widget.sourceSyncTime(recoveryData.lastEarlyRecovery.fiveHour)
  for (const family of ['small', 'medium']) {
    const words = textValues(widget.buildWidget(family, { usage: recoveryData, isCache: false }, '', new Date(sample.sourceLastSuccessfulSync))).join(' ')
    assert.match(words, /提前恢复/)
    assert.ok(words.includes(lastRecoveryTime))
    assert.match(words, /72%/)
  }
  const cachedRecovery = widget.buildWidget('small', { usage: recoveryData, isCache: true }, '', new Date(sample.sourceLastSuccessfulSync))
  assert.match(textValues(cachedRecovery).join(' '), /提前恢复.*5H/)
  assert.match(textValues(cachedRecovery).join(' '), /缓存/)
  const weekOnlyRecovery = widget.validateUsage({ ...sample, lastEarlyRecovery: { fiveHour: null, weekly: '2026-09-13T20:36:00+08:00' } })
  assert.match(widget.earlyRecoveryLabel(weekOnlyRecovery, true), /W/)
  assert.strictEqual(widget.earlyRecoveryLabel(widget.validateUsage(sample)), null)
  const simultaneousRecovery = widget.validateUsage({ ...sample, lastEarlyRecovery: {
    fiveHour: "2026-11-06T15:37:04Z", weekly: "2026-11-06T23:37:04+08:00",
  } })
  const recoveryTime = widget.sourceSyncTime(simultaneousRecovery.lastEarlyRecovery.fiveHour)
  const recoveryWidget = widget.buildWidget("medium", { usage: simultaneousRecovery, isCache: false }, "", new Date("2026-11-30T11:50:51Z"))
  assert.ok(textValues(recoveryWidget).includes(`提前恢复 5H/W ${recoveryTime}`))
  assert.strictEqual(widget.earlyRecoveryLabel({ lastEarlyRecovery: {
    fiveHour: "2026-11-06T15:37:04Z", weekly: "2026-11-06T15:37:05Z",
  } }, true), `提前恢复 W ${recoveryTime}`)


  // Regression: a stuck native download must settle through its own timeout.
  // The test watchdog catches the old unbounded implementation rather than hanging the suite.
  const deadlineFile = "/documents/CodexMeter/usage.json"
  const deadlineCacheFile = "/documents/CodexMeter/last-valid-usage.json"
  const stuck = new MemoryFileManager({ [deadlineFile]: JSON.stringify(sample) })
  let finishDownload
  stuck.downloadFileFromiCloud = () => new Promise(resolve => { finishDownload = resolve })
  let sourceReads = 0
  stuck.readString = () => { sourceReads += 1; return JSON.stringify(sample) }
  const timeoutCache = new MemoryFileManager({ [deadlineCacheFile]: JSON.stringify(sample) })
  let watchdog
  let timedOut
  try {
    timedOut = await Promise.race([
      widget.loadUsage(stuck, timeoutCache, 5),
      new Promise((_, reject) => { watchdog = setTimeout(() => reject(new Error('Download did not fall back by its deadline')), 500) }),
    ])
  } finally { clearTimeout(watchdog) }
  assert.strictEqual(timedOut.error, "timeout")
  assert.strictEqual(timedOut.isCache, true)
  assert.strictEqual(timedOut.usage.sourceLastSuccessfulSync, sample.sourceLastSuccessfulSync)
  assert.match(widget.diagnosticMessage(timedOut), /超时/)
  const cacheBeforeLateDownload = JSON.stringify(timeoutCache.files)
  finishDownload()
  await new Promise(resolve => setImmediate(resolve))
  assert.strictEqual(sourceReads, 0, 'A late native download must not read or overwrite the cache')
  assert.strictEqual(JSON.stringify(timeoutCache.files), cacheBeforeLateDownload)
  const neverDownloads = new MemoryFileManager({ [deadlineFile]: JSON.stringify(sample) })
  neverDownloads.downloadFileFromiCloud = () => new Promise(() => {})
  const noCacheTimeout = await widget.loadUsage(neverDownloads, new MemoryFileManager(), 5)
  assert.strictEqual(noCacheTimeout.error, "timeout")
  assert.strictEqual(noCacheTimeout.usage, null)
  assert.strictEqual(noCacheTimeout.isCache, false)
  assert.ok(!textValues(widget.buildWidget('small', noCacheTimeout)).some(x => x.includes('%')))
  let rejectDownload
  const lateFailure = new MemoryFileManager({ [deadlineFile]: JSON.stringify(sample) })
  lateFailure.downloadFileFromiCloud = () => new Promise((_, reject) => { rejectDownload = reject })
  assert.strictEqual((await widget.loadUsage(lateFailure, timeoutCache, 5)).error, 'timeout')
  rejectDownload(new Error('late iCloud failure'))
  await new Promise(resolve => setImmediate(resolve))
  assert.strictEqual(activeTimers.size, 0)
  const recovered = await widget.loadUsage(new MemoryFileManager({ [deadlineFile]: JSON.stringify(sample) }), timeoutCache)
  assert.strictEqual(recovered.isCache, false)
  assert.strictEqual(recovered.error, null)
  assert.strictEqual(timerIntervals.at(-1), 8000)
  assert.strictEqual(activeTimers.size, 0, 'Successful reads cancel the outstanding deadline')

  const sourceDate = new Date(sample.sourceLastSuccessfulSync)
  const sourceTime = `${sourceDate.getMonth() + 1}/${sourceDate.getDate()} ${String(sourceDate.getHours()).padStart(2, '0')}:${String(sourceDate.getMinutes()).padStart(2, '0')}`
  assert.strictEqual(widget.sourceSyncTime(sample.sourceLastSuccessfulSync), sourceTime)
  assert.strictEqual(widget.sourceSyncTime('not-a-date'), '时间不可用')
  if (process.env.TZ === 'Asia/Shanghai') {
    assert.strictEqual(widget.sourceSyncTime('2026-10-26T06:30:00Z'), '10/26 14:30')
    assert.strictEqual(widget.sourceSyncTime('2025-12-31T16:15:00Z'), '1/1 00:15')
  } else if (process.env.TZ === 'UTC') {
    assert.strictEqual(widget.sourceSyncTime('2026-10-26T06:30:00Z'), '10/26 06:30')
  } else if (process.env.TZ === 'America/New_York') {
    assert.strictEqual(widget.sourceSyncTime('2026-11-01T05:30:00Z'), '11/1 01:30')
    assert.strictEqual(widget.sourceSyncTime('2026-11-01T06:30:00Z'), '11/1 01:30')
  }
  const exactTime = widget.freshnessInfo({ ...sample, exportedAt: '2026-12-31T23:59:00Z' }, false, sourceDate)
  assert.strictEqual(exactTime.syncTime, sourceTime)
  assert.match(exactTime.compactText, /更新/)
  assert.ok(exactTime.compactText.includes(sourceTime))
  assert.ok(!exactTime.compactText.includes('刚刚'), 'Visible copy must not remain freshly labelled after a stale rendering')
  for (const family of ['small', 'medium', 'accessoryRectangular', 'accessoryCircular']) {
    for (const isCache of [false, true]) {
      const words = textValues(widget.buildWidget(family, { usage: sample, isCache }, 'weekly', sourceDate)).join(' ')
      assert.ok(words.includes(sourceTime), `${family} must show the source timestamp, including cached data`)
      assert.ok(!words.includes('刚刚同步'))
    }
  }
  const overSixHours = new Date(sourceDate.getTime() + 7 * 3600000)
  const expiredTime = widget.freshnessInfo(sample, true, overSixHours)
  assert.ok(expiredTime.compactText.includes(sourceTime))
  assert.match(expiredTime.compactText, /过期|缓存/)

  const planNow = new Date("2026-10-04T02:10:00Z")
  const planned = widget.validateUsage({ ...sample, sourceStatus: "connected",
    sourceLastSuccessfulSync: planNow.toISOString(), exportedAt: planNow.toISOString(),
    planning: { state: "increase", generatedAt: planNow.toISOString(),
      shortReset: "2026-10-04T06:30:00Z", weeklyReset: "2026-10-10T00:26:00Z",
      weeklyBudgetNext24Hours: 13.8, shortBudgetNextHour: 18 } })
  const freshPlan = widget.freshnessInfo(planned, false, planNow)
  assert.strictEqual(widget.planningLabel(planned, freshPlan, planNow), "可以加量 · 24h周预算 13.8点")
  assert.strictEqual(widget.planningLabel(planned, widget.freshnessInfo(planned, true, planNow), planNow), "规划 · 等待最新额度")
  assert.strictEqual(widget.planningLabel(planned, freshPlan, new Date(planNow.getTime() + 301000)), "规划 · 等待最新额度")
  assert.strictEqual(widget.planningLabel(planned, freshPlan, new Date(planNow.getTime() - 1000)), "规划 · 等待最新额度")
  assert.strictEqual(widget.planningLabel({ ...planned, planning: { ...planned.planning, shortReset: planNow.toISOString() } }, freshPlan, planNow), "规划 · 等待最新额度")
  assert.strictEqual(widget.validateUsage({ ...sample, planning: { state: "madeUp" } }).planning, null)
  assert.strictEqual(widget.validateUsage({ ...sample, planning: { ...planned.planning, weeklyBudgetNext24Hours: 101 } }).planning, null)
  assert.strictEqual(widget.validateUsage(sample).planning, null)
  assert.ok(textValues(widget.buildWidget("medium", { usage: planned, isCache: false }, "", planNow)).some(x => x.includes("24 小时建议用量")))
  assert.ok(textValues(widget.buildWidget("small", { usage: planned, isCache: false }, "", planNow)).includes("可以加量"))
  const valid = widget.validateUsage(sample)
  assert.strictEqual(valid.schemaVersion, 1)
  assert.strictEqual(valid.fiveHour.remainingPercent, 72)
  assert.strictEqual(valid.weekly.remainingPercent, 81)

  const resetNow = new Date("2026-10-02T08:00:00Z")
  const resetUsage = { ...valid,
    fiveHour: { ...valid.fiveHour, resetAt: "2026-10-02T10:00:00Z" },
    weekly: { ...valid.weekly, resetAt: "2026-10-02T09:00:00Z" } }
  const gifted = { ...resetUsage, fullReset: { availableCount: 1, credits: [{ expiresAt: "2026-10-20T09:00:00Z" }] } }
  const cachedGift = widget.validateUsage({ ...sample, fullReset: { ...gifted.fullReset, detailsAreCached: true, detailsLastSuccessfulSync: "2026-10-19T09:00:00Z" } })
  assert.equal(cachedGift.fullReset.detailsAreCached, true)
  assert.equal(cachedGift.fullReset.detailsLastSuccessfulSync, "2026-10-19T09:00:00Z")
  for (const badDetails of [
    { detailsAreCached: "true" },
    { detailsLastSuccessfulSync: "bad" },
    { credits: [{ expiresAt: "bad" }] },
  ]) {
    const partial = widget.validateUsage({ ...sample, fullReset: { ...gifted.fullReset, ...badDetails } })
    assert.equal(partial.fiveHour.remainingPercent, 72)
    assert.equal(partial.weekly.remainingPercent, 81)
    assert.equal(partial.fullReset.availableCount, 1)
    assert.equal(partial.fullReset.credits, null)
    assert.match(widget.giftExpiryLabel(partial), /到期时间未提供/)
  }
  const checking = widget.validateUsage({ ...sample, exportedAt: resetNow.toISOString(),
    sourceStatus: "connected", fullReset: { availableCount: 1, isCheckingDetails: true } })
  assert.match(widget.giftExpiryLabel(checking, resetNow), /核对中/)
  assert.doesNotMatch(widget.giftExpiryLabel(checking, new Date(+resetNow + 60000)), /核对中/)
  assert.match(widget.giftExpiryLabel(cachedGift, resetNow), /上次记录/)
  assert.match(widget.giftExpiryLabel(cachedGift, new Date("2026-10-21T00:00:00Z")), /上次记录.*已到期/)
  assert.match(widget.giftExpiryLabel(gifted, resetNow), /赠送重置.*2026-10-20.*到期/)
  assert.match(widget.giftExpiryLabel(resetUsage, resetNow), /当前不可用/)
  assert.match(widget.giftExpiryLabel({ ...gifted, fullReset: { availableCount: 0 } }, resetNow), /暂无可用/)
  assert.match(widget.giftExpiryLabel({ ...gifted, fullReset: { availableCount: 1, credits: [{}] } }, resetNow), /未提供/)
  assert.match(widget.giftExpiryLabel(gifted, new Date("2026-10-21T00:00:00Z")), /已到期/)
  assert.strictEqual(widget.validateUsage({ ...sample, fullReset: gifted.fullReset }).fullReset.availableCount, 1)
  const withExpiredCredit = { ...gifted, fullReset: { ...gifted.fullReset,
    credits: [{ expiresAt: "2026-10-01T08:00:00Z" }, ...gifted.fullReset.credits] } }
  assert.match(widget.giftExpiryLabel(withExpiredCredit, resetNow), /2026-10-20.*到期/)
  for (const family of ["small", "medium"]) {
    const values = textValues(widget.buildWidget(family, { usage: gifted, isCache: false }, null, resetNow)).join(" ")
    assert.match(values, /赠送重置.*2026-10-20/)
    assert.match(values, /2026-10-02T10:00/)
    assert.match(values, /2026-10-02T09:00/)
  }

  const oldGift = { ...gifted, sourceLastSuccessfulSync: resetNow.toISOString(),
    fullReset: { ...gifted.fullReset, detailsLastSuccessfulSync: new Date(+resetNow - 31 * 60000).toISOString() } }
  for (const family of ["small", "medium", "accessoryRectangular"]) {
    for (const [usage, isCache] of [[oldGift, false], [gifted, true]]) {
      const words = textValues(widget.buildWidget(family, { usage, isCache }, "", resetNow)).join(" ")
      assert.match(words, /日期待确认/)
      assert.doesNotMatch(words, /2026-10-20/)
    }
  }
  const cachedView = widget.buildWidget("medium", { usage: cachedGift, isCache: false }, "", resetNow)
  assert.match(textValues(cachedView).join(" "), /日期待确认/)
  const split = widget.validateUsage({ ...sample, weekly: { ...sample.weekly, syncedAt: new Date(+sourceDate - 7200000).toISOString() } })
  assert.strictEqual(widget.freshnessInfo(split, false, sourceDate).level, "stale")
  assert.match(textValues(widget.buildWidget("medium", {usage: split}, "", sourceDate)).join(" "), /待更新/)
  assert.match(widget.earlyRecoveryLabel({lastEarlyRecovery: {...recoveryData.lastEarlyRecovery, acrossGap: true}}, true), /发现/)
  const giftNow = new Date(2026, 10, 29, 8)
  for (const [hours, lightColor] of [[2, "A72338"], [72, "984400"], [73, "895500"], [169, "465875"]]) {
    const expiresAt = new Date(+giftNow + hours * 3600000).toISOString()
    const later = new Date(+giftNow + (hours + 24) * 3600000).toISOString()
    const earlier = new Date(+giftNow - 3600000).toISOString()
    const fullReset = { availableCount: 2, credits: [
      { expiresAt: later }, { expiresAt: earlier }, { expiresAt },
    ], detailsAreCached: false }
    const usage = { ...sample, fullReset, lastEarlyRecovery: { fiveHour: earlier } }
    const view = widget.buildWidget("medium", { usage, isCache: false }, "", giftNow)
    const divider = view.children.findIndex(child => child.size?.height === 1)
    const footerRows = view.children.slice(divider + 1).filter(child => child.direction === "horizontal")
    assert.strictEqual(footerRows.length, 2)
    for (const row of footerRows) {
      assert.strictEqual(row.children[0].size.width, widget.mediumColumnWidth())
      assert.strictEqual(row.children[2].size.width, widget.mediumColumnWidth())
      for (const cell of [row.children[0], row.children[2]]) {
        if (cell.children.length) {
          assert.strictEqual(cell.direction, "horizontal")
          assert.strictEqual(cell.children.at(-1).spacer, true)
        }
      }
    }
    assert.strictEqual(footerRows[0].children[0].children[0].value, "赠送重置 · 待核对")
    assert.match(footerRows[0].children[2].children[0].value, /^提前恢复/)
    assert.match(footerRows[1].children[2].children[0].value, /更新 /)
    const expiry = footerRows[1].children[0].children[0]
    assert.ok(expiry.value.includes(expiresAt.slice(0, 16)))
    assert.strictEqual(textValues(view).filter(value => value.includes("到期")).length, 1)
    assert.strictEqual(expiry.textColor.light.hex, lightColor)
    assert.ok(expiry.value.startsWith(hours === 2 ? "今天 " : "最近 "))
  }

  const latestGrantedAt = new Date(+giftNow - 3600000).toISOString()
  const grantSnapshot = widget.validateUsage({ ...sample, sourceStatus: "connected",
    sourceLastSuccessfulSync: giftNow.toISOString(), fullReset: { ...gifted.fullReset, latestGrantedAt } })
  assert.ok(!textValues(widget.buildWidget("medium", { usage: grantSnapshot, isCache: false }, "", giftNow))
    .some(value => value.includes("发放")))

  assert.throws(() => widget.validateUsage({ ...sample, schemaVersion: 2 }))
  assert.throws(() => widget.validateUsage({ ...sample, sourceLastSuccessfulSync: "bad" }))
  assert.doesNotThrow(() => widget.validateUsage({ ...sample, fiveHour: null, weekly: null }))

  const dataFile = "/documents/CodexMeter/usage.json"
  const cacheFile = "/documents/CodexMeter/last-valid-usage.json"
  const live = await widget.loadUsage(new MemoryFileManager({ [dataFile]: JSON.stringify(sample) }), new MemoryFileManager())
  assert.strictEqual(live.isCache, false)
  assert.strictEqual(activeTimers.size, 0)

  const invalidGift = { ...sample, fullReset: { availableCount: 4, credits: [{ expiresAt: "bad" }] } }
  const partialLive = await widget.loadUsage(
    new MemoryFileManager({ [dataFile]: JSON.stringify(invalidGift) }), new MemoryFileManager())
  assert.equal(partialLive.error, null)
  assert.equal(partialLive.isCache, false)
  assert.equal(partialLive.usage.fiveHour.remainingPercent, 72)
  assert.equal(partialLive.usage.weekly.remainingPercent, 81)
  assert.equal(partialLive.usage.fullReset.availableCount, 4)
  assert.equal(partialLive.usage.fullReset.credits, null)

  const newer = { ...sample, sourceLastSuccessfulSync: "2026-10-02T08:01:00Z", exportedAt: "2026-10-02T08:01:01Z" }
  const olderCloud = { ...sample, sourceLastSuccessfulSync: "2026-10-02T08:00:00Z", exportedAt: "2026-10-02T08:00:01Z" }
  const newestCache = new MemoryFileManager({ [cacheFile]: JSON.stringify(newer) })
  const lagging = await widget.loadUsage(new MemoryFileManager({ [dataFile]: JSON.stringify(olderCloud) }), newestCache)
  assert.strictEqual(lagging.usage.sourceLastSuccessfulSync, newer.sourceLastSuccessfulSync)
  assert.strictEqual(lagging.isCache, true)
  assert.strictEqual(lagging.error, "lagging")
  assert.strictEqual(JSON.parse(newestCache.files[cacheFile]).sourceLastSuccessfulSync, newer.sourceLastSuccessfulSync)
  assert.match(widget.diagnosticMessage(lagging), /iCloud.*较旧/)
  const overlappingCache = new MemoryFileManager()
  const slowerRead = new MemoryFileManager({ [dataFile]: JSON.stringify(olderCloud) })
  let finishOlderRead
  slowerRead.downloadFileFromiCloud = () => new Promise(resolve => { finishOlderRead = resolve })
  const pendingOlderRead = widget.loadUsage(slowerRead, overlappingCache)
  await widget.loadUsage(new MemoryFileManager({ [dataFile]: JSON.stringify(newer) }), overlappingCache)
  finishOlderRead()
  const overlap = await pendingOlderRead
  assert.strictEqual(overlap.error, "lagging")
  assert.strictEqual(JSON.parse(overlappingCache.files[cacheFile]).sourceLastSuccessfulSync, newer.sourceLastSuccessfulSync)
  const newerState = { ...newer, exportedAt: "2026-10-02T08:02:00Z", sourceStatus: "offline" }
  const stateUpdate = await widget.loadUsage(new MemoryFileManager({ [dataFile]: JSON.stringify(newerState) }), newestCache)
  assert.strictEqual(stateUpdate.usage.sourceStatus, "offline")
  assert.strictEqual(stateUpdate.isCache, false)
  const freshSource = { ...newer, sourceLastSuccessfulSync: "2026-10-02T08:03:00Z", exportedAt: "2026-10-02T08:03:01Z" }
  const lateExport = { ...olderCloud, exportedAt: "2026-10-02T08:04:00Z" }
  const sourceWins = await widget.loadUsage(new MemoryFileManager({ [dataFile]: JSON.stringify(freshSource) }), new MemoryFileManager({ [cacheFile]: JSON.stringify(lateExport) }))
  assert.strictEqual(sourceWins.usage.sourceLastSuccessfulSync, freshSource.sourceLastSuccessfulSync)

  const missing = await widget.loadUsage(new MemoryFileManager(), new MemoryFileManager())
  assert.strictEqual(missing.usage, null)

  const cachedManager = new MemoryFileManager({ [cacheFile]: JSON.stringify(sample) })
  const malformed = await widget.loadUsage(new MemoryFileManager({ [dataFile]: "{" }), cachedManager)
  assert.strictEqual(malformed.isCache, true)

  const downloadFailed = await widget.loadUsage(
    new MemoryFileManager({ [dataFile]: JSON.stringify(sample) }, new Error("iCloud unavailable")),
    new MemoryFileManager({ [cacheFile]: JSON.stringify(sample) })
  )
  assert.strictEqual(downloadFailed.isCache, true)
  assert.strictEqual(activeTimers.size, 0, 'Failed reads also invalidate the timer')
  const badPathManager = new MemoryFileManager()
  badPathManager.documentsDirectory = () => { throw new Error("iCloud directory unavailable") }
  const badPath = await widget.loadUsage(badPathManager, cachedManager)
  assert.strictEqual(badPath.isCache, true)
  assert.match(widget.diagnosticMessage(missing), /Mac/)
  assert.match(widget.diagnosticMessage(malformed), /格式/)
  assert.match(widget.diagnosticMessage(downloadFailed), /iCloud/)

  const staleNow = new Date(new Date(sample.sourceLastSuccessfulSync).getTime() + 7 * 3600 * 1000)
  assert.strictEqual(widget.freshnessInfo(sample, false, staleNow).level, "expired")
  assert.match(widget.freshnessInfo({ ...sample, sourceStatus: "offline" }, false, new Date(sample.sourceLastSuccessfulSync)).text, /离线/)
  assert.match(widget.freshnessInfo({ ...sample, sourceStatus: "refreshing" }, false, new Date(sample.sourceLastSuccessfulSync)).text, /更新中/)
  const offlineSnapshot = { ...sample, sourceStatus: "offline" }
  const offlineSync = widget.sourceSyncTime(sample.sourceLastSuccessfulSync)
  for (const [ageHours, expected] of [[1, `同步 ${offlineSync}`], [7, `已过期 · 同步 ${offlineSync}`]]) {
    const now = new Date(Date.parse(sample.sourceLastSuccessfulSync) + ageHours * 3600000)
    const values = textValues(widget.buildWidget("medium", { usage: offlineSnapshot, isCache: true }, "", now))
    assert.ok(values.includes("Mac 离线 · 上次同步"))
    assert.strictEqual(values.at(-1), expected)
  }
  const staleOffline = widget.freshnessInfo({ ...sample, sourceStatus: "offline" }, false, new Date(new Date(sample.sourceLastSuccessfulSync).getTime() + 3 * 3600 * 1000))
  assert.strictEqual((staleOffline.text.match(/⚠/g) || []).length, 1)
  assert.strictEqual(widget.resetLabel("2026-01-01T00:00:00Z", new Date("2026-01-01T00:01:00Z")), "等待 Mac 更新")
  assert.strictEqual(widget.resetLabel("2026-01-01T01:00:00Z", new Date("2026-01-01T00:00:00Z")), "1小时0分后")
  assert.strictEqual(widget.freshnessInfo({ ...sample, exportedAt: staleNow.toISOString() }, false, staleNow).level, "expired")
  assert.match(widget.resetDetailLabel(sample.fiveHour.resetAt, new Date(sample.sourceLastSuccessfulSync)), / · /)
  assert.strictEqual(widget.resetDetailLabel("2026-01-01T00:00:00Z", new Date("2026-01-01T00:01:00Z")), "等待 Mac 更新")

  const families = ["small", "medium", "accessoryRectangular", "accessoryCircular"]
  assert.deepStrictEqual(families.map(widget.rendererName), families)
  assert.deepStrictEqual(families.map(widget.previewMethodName), ["presentSmall", "presentMedium", "presentAccessoryRectangular", "presentAccessoryCircular"])
  for (const family of families) {
    const rendered = widget.buildWidget(family, { usage: valid, isCache: false }, "weekly", new Date(sample.sourceLastSuccessfulSync))
    assert.ok(rendered instanceof ListWidget)
    const tap = new URL(rendered.url)
    assert.strictEqual(tap.protocol, "scriptable:")
    assert.strictEqual(tap.searchParams.get("scriptName"), "My Meter")
    assert.strictEqual(tap.searchParams.get("family"), family)
    assert.strictEqual(tap.searchParams.get("window"), "weekly")
  }
  for (const family of families) {
    for (const state of ["offline", "cached", "refreshing", "codexNotFound", "appServerUnavailable", "dataUnavailable", "error"]) {
      const rendered = widget.buildWidget(family, { usage: { ...valid, sourceStatus: state }, isCache: false }, "weekly", new Date(sample.sourceLastSuccessfulSync))
      assert.ok(textValues(rendered).length > 0)
      assert.match(textValues(rendered).join(" "), /⚠|更新中/)
    }
    for (const windows of [{ fiveHour: null }, { weekly: null }, { fiveHour: null, weekly: null }]) {
      const rendered = widget.buildWidget(family, { usage: { ...valid, ...windows }, isCache: false }, "weekly", new Date(sample.sourceLastSuccessfulSync))
      assert.ok(textValues(rendered).length > 0)
    }
  }
  for (const family of families) {
    const cached = widget.buildWidget(family, { usage: valid, isCache: true }, "weekly", new Date(sample.sourceLastSuccessfulSync))
    assert.match(textValues(cached).join(" "), /缓存|⚠/)
    const expired = widget.buildWidget(family, { usage: valid, isCache: false }, "weekly", staleNow)
    assert.match(textValues(expired).join(" "), /过期|⚠/)
  }
  const overdue = { ...valid, fiveHour: { ...valid.fiveHour, resetAt: "2026-01-01T00:00:00Z" } }
  const overdueCircle = widget.buildWidget("accessoryCircular", { usage: overdue, isCache: false }, "fiveHour", new Date(sample.sourceLastSuccessfulSync))
  assert.match(textValues(overdueCircle).join(" "), /待更新/)
  assert.ok(widget.freshnessInfo({ ...sample, sourceStatus: "offline" }, false, new Date(sample.sourceLastSuccessfulSync)).compactText.includes("Mac 离线"))
  const partial = widget.buildWidget("medium", { usage: { ...valid, weekly: null }, isCache: false }, null, new Date(sample.sourceLastSuccessfulSync))
  assert.ok(textValues(partial).includes("--"))

  const circularEmpty = widget.buildWidget("accessoryCircular", { usage: null, isCache: false }, null)
  assert.deepStrictEqual(textValues(circularEmpty), ["C", "--"])
  assert.strictEqual(new URL(circularEmpty.url).searchParams.get("family"), "accessoryCircular")

  assert.deepStrictEqual(JSON.parse(JSON.stringify(widget.invocationOptions(
    { runsInWidget: false, widgetFamily: null },
    { queryParameters: { family: "accessoryCircular", window: "weekly" } }
  ))), { family: "accessoryCircular", parameter: "weekly" })
  assert.deepStrictEqual(JSON.parse(JSON.stringify(widget.invocationOptions(
    { runsInWidget: true, widgetFamily: "small" },
    { widgetParameter: "fiveHour", queryParameters: { family: "medium", window: "weekly" } }
  ))), { family: "small", parameter: "fiveHour" })

  for (const runsInWidget of [true, false]) {
    let alerts = 0
    let completed = 0
    let widgets = 0
    const execution = {
      ...context,
      FileManager: { iCloud() { throw new Error("unavailable") }, local() { return new MemoryFileManager() } },
      config: { runsInWidget, widgetFamily: "medium" }, args: {},
      Alert: class { addAction() {} async presentAlert() { alerts += 1 } },
      Script: { setWidget(value) { widgets += 1; assert.strictEqual(value.refreshAfterDate, null) }, complete() { completed += 1 } },
    }
    await vm.runInNewContext(`(async () => {\n${scriptSource}\n})()`, execution)
    assert.strictEqual(alerts, runsInWidget ? 0 : 1)
    assert.strictEqual(widgets, runsInWidget ? 1 : 0)
    assert.strictEqual(completed, 1)
  }

  for (const family of families) {
    const value = widget.buildWidget(family, { usage: valid, isCache: false }, "return-home", new Date(sample.sourceLastSuccessfulSync))
    assert.strictEqual(new URL(value.url).searchParams.get("returnHome"),
      family === "small" || family === "medium" ? "1" : null)
  }

  // A tap rereads iCloud and finishes without any modal, including on download failure.
  for (const [downloadError, returnHome, family, shouldOpen] of [
    [null, undefined, "medium", false],
    [new Error("iCloud unavailable"), undefined, "medium", false],
    [null, "1", "medium", true],
    [new Error("iCloud unavailable"), "1", "small", true],
    [null, "1", "accessoryCircular", false],
  ]) {
    const cloud = new MemoryFileManager({ [dataFile]: JSON.stringify(grantSnapshot) }, downloadError)
    const events = []
    const download = cloud.downloadFileFromiCloud.bind(cloud)
    cloud.downloadFileFromiCloud = async file => {
      try { await download(file) }
      finally { events.push("download-finished") }
    }
    await vm.runInNewContext(`(async () => {\n${scriptSource}\n})()`, {
      ...context,
      FileManager: { iCloud: () => cloud, local: () => new MemoryFileManager() },
      config: { runsInWidget: false }, args: { queryParameters: { family, returnHome } },
      Alert: class { constructor() { assert.fail("Widget tap must not show an alert") } },
      ListWidget: class { constructor() { assert.fail("Widget tap must not create a preview") } },
      Safari: { open(value) {
        const url = new URL(value)
        assert.strictEqual(url.protocol, "shortcuts:")
        assert.strictEqual(url.hostname, "run-shortcut")
        assert.strictEqual(url.searchParams.get("name"), "Codex Meter 返回桌面")
        events.push("open-shortcut")
      } },
      Script: { complete() { events.push("complete") } },
    })
    assert.deepStrictEqual(events, shouldOpen
      ? ["download-finished", "open-shortcut", "complete"]
      : ["download-finished", "complete"])
  }

  // Full entry point with a stuck iCloud provider, using the native Timer API
  // mock at an accelerated interval. Both entry paths must finish and retain data.
  for (const runsInWidget of [true, false]) {
    let completed = 0, alerts = 0, result
    const cloud = new MemoryFileManager({ [dataFile]: JSON.stringify(sample) })
    cloud.downloadFileFromiCloud = () => new Promise(() => {})
    const execution = {
      ...context,
      Timer: { schedule(milliseconds, repeats, callback) {
        assert.strictEqual(milliseconds, 8000)
        return context.Timer.schedule(5, repeats, callback)
      } },
      FileManager: { iCloud: () => cloud, local: () => new MemoryFileManager({ [cacheFile]: JSON.stringify(sample) }) },
      config: { runsInWidget, widgetFamily: 'medium' }, args: {},
      Alert: class {
        addAction() {}
        async presentAlert() { alerts += 1; assert.match(this.message, /超时.*\n\n.*缓存/) }
      },
      Script: { setWidget(value) { result = value }, complete() { completed += 1 } },
    }
    await vm.runInNewContext(`(async () => {\n${scriptSource}\n})()`, execution)
    assert.strictEqual(completed, 1)
    assert.strictEqual(alerts, runsInWidget ? 0 : 1)
    if (runsInWidget) {
      const words = textValues(result).join(' ')
      assert.ok(words.includes(sourceTime))
      assert.match(words, /缓存/)
    }
    assert.strictEqual(activeTimers.size, 0)
  }

  if (process.env.CODEXMETER_REAL_SNAPSHOT) {
    const real = widget.validateUsage(JSON.parse(fs.readFileSync(process.env.CODEXMETER_REAL_SNAPSHOT, "utf8")))
    for (const family of families) {
      assert.ok(textValues(widget.buildWidget(family, { usage: real, isCache: false }, "weekly")).length > 0)
    }
    console.log(`Real snapshot parsed: schema ${real.schemaVersion}, status ${real.sourceStatus}, 5H ${real.fiveHour?.remainingPercent ?? "unavailable"}%, W ${real.weekly?.remainingPercent ?? "unavailable"}%`)
  }

  console.log("CodexMeter.js: contract, timeout/cache/late-result, source timestamp, entry-point, reset/planning and four-layout checks passed (Scriptable API mocks; not iPhone execution)")
}

run().catch(error => {
  console.error(error)
  process.exitCode = 1
})
