import Foundation
import XCTest
@testable import CodexMeter

final class CodexAppServerClientTests: XCTestCase {
    func testBundleDiscoveryFindsExecutableAfterUnknownDirectoryChange() throws {
        let script = try makeExecutableScript("#!/bin/sh\nexit 0\n")
        let app = script.deletingLastPathComponent().appendingPathComponent("Client.app")
        let nested = app.appendingPathComponent("Contents/Resources/new-layout/bin/codex")
        try FileManager.default.createDirectory(at: nested.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: script, to: nested)
        XCTAssertEqual(CodexAppServerClient.executable(in: app)?.resolvingSymlinksInPath(), nested.resolvingSymlinksInPath())
        XCTAssertNil(CodexAppServerClient.executable(in: app.appendingPathComponent("Missing.app")))
    }

    func testSelectedClientBookmarkRestoresWithoutChangingGlobalSettings() throws {
        let script = try makeExecutableScript("#!/bin/sh\nexit 0\n")
        let name = "CodexMeterBookmarkTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let data = try script.deletingLastPathComponent().bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        defaults.set(data, forKey: "codexMeter.clientApplicationBookmark")
        let restored = try XCTUnwrap(CodexAppServerClient.selectedApplication(defaults: defaults))
        XCTAssertEqual(restored.standardizedFileURL.path, script.deletingLastPathComponent().standardizedFileURL.path)
        defaults.set(Data([0, 1, 2]), forKey: "codexMeter.clientApplicationBookmark")
        XCTAssertNil(CodexAppServerClient.selectedApplication(defaults: defaults))
    }

    func testDiscoverySkipsMissingOldLocationAndFindsNestedExecutable() throws {
        let executable = try makeExecutableScript("#!/bin/sh\nexit 0\n")
        XCTAssertEqual(CodexAppServerClient.findExecutable(candidatePaths: [
            executable.deletingLastPathComponent().appendingPathComponent("missing-old-codex").path,
            executable.path
        ]), executable)
        XCTAssertNil(CodexAppServerClient.findExecutable(candidatePaths: ["/missing-codex"]))
    }

    func testSilentServerRequestTimesOutInsteadOfWaitingForever() async throws {
        let executable = try makeExecutableScript(
            """
            #!/bin/sh
            while IFS= read -r line; do
              :
            done
            """
        )
        let client = CodexAppServerClient(executableURL: executable, requestTimeout: 0.1)

        do {
            _ = try await client.readRateLimits()
            XCTFail("Expected the silent App Server to time out")
        } catch let error as CodexAppServerClientError {
            guard case .requestTimedOut = error else {
                return XCTFail("Expected requestTimedOut, received \(error)")
            }
        }
    }

    func testServerClosingStdinWhileAliveReturnsAnError() async throws {
        let executable = try makeExecutableScript("""
            #!/bin/sh
            IFS= read -r line || exit 1
            # Complete exec before acknowledging initialization so the shell
            # cannot retain a saved duplicate of stdin during the next write.
            exec /bin/sh -c 'echo "$1"; exec /bin/sleep 12' stub '{"id":1,"result":{}}' 0<&-
            """)
        let client = CodexAppServerClient(executableURL: executable, requestTimeout: 4)
        defer { client.stop() }
        // Prove the fixture acknowledged initialization before testing the broken pipe.
        try await client.connect()
        do {
            _ = try await client.readRateLimits()
            XCTFail("Expected a closed input pipe to fail the request")
        } catch let error as CodexAppServerClientError {
            guard case .serverUnavailable = error else {
                return XCTFail("Expected a transport error, received \(error)")
            }
        }
    }

    func testTransportErrorsRequireFreshAppServerConnection() {
        XCTAssertTrue(CodexAppServerClientError.requestTimedOut.shouldInvalidateConnection)
        XCTAssertTrue(CodexAppServerClientError.serverUnavailable("closed").shouldInvalidateConnection)
        XCTAssertFalse(CodexAppServerClientError.malformedResponse.shouldInvalidateConnection)
        XCTAssertFalse(CodexAppServerClientError.executableNotFound.shouldInvalidateConnection)
    }

    func testMissingResetDetailsRetryUsesExplicitDetailedRead() async throws {
        let trace = FileManager.default.temporaryDirectory.appendingPathComponent("reset-fixture-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: trace) }
        let executable = try makeExecutableScript("""
        #!/bin/sh
        reads=0
        while IFS= read -r line; do
          printf '%s\\n' "$line" >> "\(trace.path)"
          case "$line" in
            *initialize*) echo '{"id":1,"result":{}}' ;;
            *)
              reads=$((reads + 1))
              if [ "$reads" -eq 1 ]; then
                echo '{"id":2,"result":{"rateLimits":{"primary":null,"secondary":null},"rateLimitResetCredits":{"availableCount":1,"credits":null}}}'
              else
                echo '{"id":3,"result":{"rateLimits":{"primary":null,"secondary":null},"rateLimitResetCredits":{"availableCount":1,"credits":[{"id":"test-credit","grantedAt":100,"expiresAt":200,"status":"available","resetType":"codexRateLimits"}]}}}'
              fi ;;
          esac
        done
        """)
        let client = CodexAppServerClient(executableURL: executable, requestTimeout: 3)
        defer { client.stop() }
        let response = try await client.readRateLimits()
        let requests = try String(contentsOf: trace).split(separator: "\n").map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
        XCTAssertEqual(requests.count, 3, "Exactly one detail retry is allowed")
        for request in requests.dropFirst() {
            let params = try XCTUnwrap(request["params"] as? [String: Any])
            XCTAssertEqual(params["excludeResetCreditDetails"] as? Bool, false)
        }
        XCTAssertEqual(response.rateLimitResetCredits?.availableCount, 1)
        XCTAssertEqual(response.rateLimitResetCredits?.credits?.first?.expiresAt, 200)
    }

    func testCountOnlyResetResponseRetriesOnlyOnceAndKeepsUsageOnRetryFailure() async throws {
        let original = try JSONDecoder().decode(AccountRateLimitsResponse.self, from: Data(#"{"rateLimits":{"primary":{"usedPercent":28,"windowDurationMins":300,"resetsAt":200},"secondary":null},"rateLimitResetCredits":{"availableCount":1,"credits":null}}"#.utf8))
        for retryFails in [false, true] {
            var reads = 0
            let result = try await CodexAppServerClient.readWithResetDetails {
                reads += 1
                if reads > 1 && retryFails { throw CodexAppServerClientError.requestTimedOut }
                return original
            }
            XCTAssertEqual(reads, 2)
            XCTAssertEqual(result.rateLimits.primary?.usedPercent, 28)
            XCTAssertEqual(result.rateLimitResetCredits?.availableCount, 1)
            XCTAssertNil(result.rateLimitResetCredits?.credits)
        }
        let zero = try JSONDecoder().decode(AccountRateLimitsResponse.self, from: Data(#"{"rateLimits":{"primary":null,"secondary":null},"rateLimitResetCredits":{"availableCount":0,"credits":[]}}"#.utf8))
        var reads = 0
        _ = try await CodexAppServerClient.readWithResetDetails { reads += 1; return zero }
        XCTAssertEqual(reads, 1)
    }

    func testLiveResetDetailsWhenExplicitlyEnabled() async throws {
        guard ProcessInfo.processInfo.environment["CODEXMETER_LIVE_RESET_CHECK"] == "1" else {
            throw XCTSkip("Live check is opt-in; normal tests use isolated local fixtures")
        }
        let client = CodexAppServerClient(requestTimeout: 25)
        defer { client.stop() }
        let result = try await client.readRateLimits()
        let credits = try XCTUnwrap(result.rateLimitResetCredits)
        print("Live official reset result: count=\(credits.availableCount), detailRows=\(credits.credits?.count ?? -1)")
        XCTAssertNotNil(result.rateLimits.primary)
        if credits.availableCount > 0 {
            let rows = try XCTUnwrap(credits.credits, "Official detail service remains temporarily unavailable")
            XCTAssertFalse(rows.isEmpty)
            XCTAssertTrue(rows.allSatisfy { $0.grantedAt > 0 })
        }
    }

    private func makeExecutableScript(_ contents: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CodexMeterClientTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let script = directory.appendingPathComponent("fake-codex")
        try contents.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return script
    }
}
