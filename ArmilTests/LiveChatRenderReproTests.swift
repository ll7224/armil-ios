#if canImport(UIKit) && canImport(SwiftUI) && !canImport(ArmilCore)
import SwiftUI
import UIKit
import XCTest
@testable import Armil

private final class DelayedSessionMockAPI: ArmilAPIClientProtocol, @unchecked Sendable {
    let delayNanoseconds: UInt64
    let fullSession: CockpitSession

    init(delayNanoseconds: UInt64, fullSession: CockpitSession) {
        self.delayNanoseconds = delayNanoseconds
        self.fullSession = fullSession
    }

    func checkHealth(endpoint: ValidatedEndpoint) async throws -> HealthCheckResult {
        HealthCheckResult(response: HealthResponse(ok: true, protocolVersion: 1), latencyMs: 5)
    }
    func pairDevice(endpoint: ValidatedEndpoint, request: PairDeviceRequest) async throws -> PairDeviceResponse {
        PairDeviceResponse(deviceId: "d1", deviceName: "Sim", actor: "mobile:d1", token: "tok", protocolVersion: 1)
    }
    func whoAmI(endpoint: ValidatedEndpoint, token: String) async throws -> WhoAmIResponse {
        WhoAmIResponse(actor: "mobile:d1", deviceId: "d1", deviceName: "Sim", hostName: "Mac")
    }
    func unpairCurrentDevice(endpoint: ValidatedEndpoint, token: String) async throws {}
    func fetchCockpit(endpoint: ValidatedEndpoint, token: String, limit: Int) async throws -> CockpitSnapshot {
        CockpitSnapshot(sessions: [fullSession])
    }
    func fetchSession(endpoint: ValidatedEndpoint, token: String, workItemId: String) async throws -> CockpitSession {
        try? await Task.sleep(nanoseconds: delayNanoseconds)
        return fullSession
    }
    func fetchSessionHistory(endpoint: ValidatedEndpoint, token: String, stageId: String, beforeRound: Int) async throws -> SessionHistoryResponse {
        SessionHistoryResponse(turns: [], hasMore: false)
    }
    func fetchSlashCatalog(endpoint: ValidatedEndpoint, token: String) async throws -> SlashCatalogResponse {
        SlashCatalogResponse()
    }
    func createWorkItem(endpoint: ValidatedEndpoint, token: String, request: CreateWorkItemRequest) async throws -> CockpitSession {
        fullSession
    }
    func sendInput(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, body: String, attachments: [String]) async throws {}
    func invokeSlashCommand(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, name: String, args: String?) async throws {}
    func interruptStage(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws {}
    func uploadAttachment(endpoint: ValidatedEndpoint, token: String, fileName: String, data: Data) async throws -> AttachmentUploadResponse {
        AttachmentUploadResponse(id: "a1", name: fileName)
    }
    func downloadAttachment(endpoint: ValidatedEndpoint, token: String, attachmentId: String) async throws -> DownloadedAttachment {
        DownloadedAttachment(data: Data())
    }
    func respondToApproval(endpoint: ValidatedEndpoint, token: String, stageId: String, requestId: String, attempt: Int, decision: String, message: String?, answers: [String: String]?) async throws {}
    func switchModel(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, model: String, effort: String?) async throws {}
    func switchEffort(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, effort: String) async throws {}
    func requestAgentSwitch(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, requestId: String, agentId: String, note: String?, attachments: [String]?, stopActiveDelegations: Bool) async throws -> AgentSwitchResponse {
        AgentSwitchResponse()
    }
    func cancelAgentSwitch(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, requestId: String?) async throws -> CancelSwitchResponse {
        CancelSwitchResponse()
    }
    func setPermissionMode(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, mode: PermissionMode) async throws {}
    func switchAccount(endpoint: ValidatedEndpoint, token: String, stageId: String, account: String) async throws {}
    func startGoal(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, objective: String, tokenBudget: Int?) async throws {}
    func pauseGoal(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws {}
    func resumeGoal(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws {}
    func clearGoal(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, confirmInterrupt: Bool) async throws {}
    func setCollaboration(endpoint: ValidatedEndpoint, token: String, stageId: String, enabled: Bool?, strategy: CollaborationStrategy?, strategyScope: String?, reviewers: [CollaborationReviewerSpec]?) async throws -> CollaborationPatchResponse {
        CollaborationPatchResponse(collaboration: nil)
    }
    func setCollaborationPaused(endpoint: ValidatedEndpoint, token: String, stageId: String, paused: Bool) async throws -> CollaborationPatchResponse? { nil }
    func extendCollaborationLimit(endpoint: ValidatedEndpoint, token: String, stageId: String) async throws -> CollaborationPatchResponse? { nil }
    func dispatchDelegation(endpoint: ValidatedEndpoint, token: String, stageId: String, strategy: CollaborationStrategy?) async throws {}
    func cancelDelegation(endpoint: ValidatedEndpoint, token: String, delegationId: String) async throws {}
    func fetchDiffs(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws -> StageDiffsResponse {
        StageDiffsResponse()
    }
    func acceptStage(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws {}
    func applyWorktree(endpoint: ValidatedEndpoint, token: String, workItemId: String) async throws -> WorktreeApplyReceipt {
        WorktreeApplyReceipt(applied: true)
    }
    func fetchKeepAwake(endpoint: ValidatedEndpoint, token: String) async throws -> HostKeepAwakeStatus {
        HostKeepAwakeStatus(supported: true, enabled: false, active: false, acPower: true)
    }
    func setKeepAwake(endpoint: ValidatedEndpoint, token: String, enabled: Bool) async throws -> HostKeepAwakeStatus {
        HostKeepAwakeStatus(supported: true, enabled: enabled, active: enabled, acPower: true)
    }
    func fetchPushRelay(endpoint: ValidatedEndpoint, token: String) async throws -> PushRelaySettings {
        PushRelaySettings()
    }
    func updatePushRelay(endpoint: ValidatedEndpoint, token: String, patch: PushRelayPatchRequest) async throws -> PushRelaySettings {
        PushRelaySettings()
    }
    func sendTestPush(endpoint: ValidatedEndpoint, token: String) async throws {}
}

@MainActor
final class LiveChatRenderReproTests: XCTestCase {
    private func makeSampleTurns(count: Int) -> [SessionTurn] {
        (1...count).map { round in
            SessionTurn(
                round: round,
                summary: "Round \(round)",
                events: [
                    TurnEventItem(id: "u-\(round)", kind: "user", text: "用户第 \(round) 轮提问：帮我检查移动端渲染问题并给出详细方案。"),
                    TurnEventItem(id: "t-\(round)", kind: "tool", text: "read_file LiveChatView.swift", toolName: "read_file"),
                    TurnEventItem(
                        id: "a-\(round)",
                        kind: "assistant",
                        text: """
                        ### 第 \(round) 轮分析结论
                        这是第 \(round) 轮的完整回复内容，用来模拟真实多段 Markdown 输出。

                        - 检查了 `ScrollView` 的初始锚点行为
                        - 检查了骨架屏切换到正文时的内容高度变化
                        - 确认不滑动时视口内必须立即呈现最新一轮正文
                        """
                    ),
                ]
            )
        }
    }

    private func mountInActiveWindow<Content: View>(_ view: Content) throws -> (UIWindow, UIHostingController<Content>) {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first
        let window: UIWindow
        if let scene {
            window = UIWindow(windowScene: scene)
        } else {
            window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        }
        window.windowLevel = .alert + 1
        let host = UIHostingController(rootView: view)
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        return (window, host)
    }

    func testTurnsRenderImmediatelyAfterLoadingFinishesWithoutManualScroll() async throws {
        let turns = makeSampleTurns(count: 12)
        let summarySession = CockpitSession(
            workItemId: "wi_repro_blank",
            stageId: "st_repro_blank",
            callsign: "REPR",
            title: "Repro Blank After Loading",
            projectId: "proj_1",
            projectName: "armil",
            status: .readyReview,
            turns: [],
            hasMoreHistory: true
        )
        let fullSession = CockpitSession(
            workItemId: "wi_repro_blank",
            stageId: "st_repro_blank",
            callsign: "REPR",
            title: "Repro Blank After Loading",
            projectId: "proj_1",
            projectName: "armil",
            status: .readyReview,
            turns: turns,
            hasMoreHistory: false
        )

        let tempCacheDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("armil-repro-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempCacheDir) }

        let mockAPI = DelayedSessionMockAPI(delayNanoseconds: 350_000_000, fullSession: fullSession)
        let appState = AppState(
            api: mockAPI,
            keychain: InMemoryKeychainStore(),
            snapshotCache: SnapshotCacheStore(fileURL: tempCacheDir.appendingPathComponent("snap.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: tempCacheDir)
        )
        appState.validatedEndpoint = try EndpointValidator.validate("http://127.0.0.1:4100")
        appState.credentials = StoredCredentials(
            endpointOrigin: "http://127.0.0.1:4100",
            token: "aos_dev_test",
            deviceId: "d1",
            deviceName: "Sim"
        )
        appState.snapshot = CockpitSnapshot(sessions: [summarySession])

        let rootView = NavigationStack {
            LiveChatView(workItemId: "wi_repro_blank")
                .environment(appState)
                .environment(\.armilLanguage, .zhHans)
        }

        let (window, host) = try mountInActiveWindow(rootView)
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        // Loading phase: skeleton visible
        try await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertTrue(appState.isSessionLoading("wi_repro_blank"), "Session should be loading at 120ms")

        // Wait for delayed fetchSession (350ms) + SwiftUI layout frames — ZERO manual scroll!
        try await Task.sleep(nanoseconds: 900_000_000)
        host.view.layoutIfNeeded()

        XCTAssertFalse(appState.isSessionLoading("wi_repro_blank"), "Loading must have finished")
        XCTAssertEqual(appState.session(by: "wi_repro_blank")?.turns.count, 12)

        let scrollViews = collectScrollViews(in: host.view)
            .filter { $0.bounds.height > 200 && $0.bounds.width > 200 }
        let primaryScroll = try XCTUnwrap(scrollViews.max(by: { $0.bounds.height < $1.bounds.height }))
        let visibleBounds = primaryScroll.bounds
        let contentSize = primaryScroll.contentSize
        let contentOffset = primaryScroll.contentOffset
        let nonCanvasFraction = measureVisibleViewportPixelFraction(in: window, scrollView: primaryScroll)

        // Core invariants without ANY user scroll:
        // 1. All 8 windowed rich turns laid out (> 1800pt, never frozen at skeleton height)
        XCTAssertGreaterThan(contentSize.height, 1800, "ScrollView contentSize.height (\(contentSize.height)) did not expand to render loaded turns!")
        // 2. Visible on-screen viewport pixels MUST contain actual rendered text/bubbles (not blank!)
        XCTAssertGreaterThan(nonCanvasFraction, 0.03, "Visible chat viewport is BLANK until user scrolls! (nonCanvasFraction=\(nonCanvasFraction))")
        // 3. Anchored near the bottom showing the latest turn
        let maxOffsetY = max(0, contentSize.height - visibleBounds.height + primaryScroll.adjustedContentInset.bottom)
        XCTAssertGreaterThanOrEqual(
            contentOffset.y,
            maxOffsetY - 220,
            "ScrollView not anchored near bottom after turns loaded (offsetY=\(contentOffset.y), maxOffsetY=\(maxOffsetY))"
        )

        // 4. Incremental live update: append Round 13 without manual scroll — stays rendered & anchored at bottom
        let round13 = SessionTurn(
            round: 13,
            summary: "Round 13",
            events: [
                TurnEventItem(id: "u-13", kind: "user", text: "确认一下新消息到达后自动跟到底部。"),
                TurnEventItem(id: "a-13", kind: "assistant", text: "### 第 13 轮实时回复\n已经到达，视口应自动停留在最底部且正文立刻可见。"),
            ]
        )
        appState.snapshot = CockpitSnapshot(sessions: [fullSession.updating(turns: turns + [round13])])
        try await Task.sleep(nanoseconds: 500_000_000)
        host.view.layoutIfNeeded()

        let updatedHeight = primaryScroll.contentSize.height
        let updatedMaxOffsetY = max(0, updatedHeight - primaryScroll.bounds.height + primaryScroll.adjustedContentInset.bottom)
        XCTAssertGreaterThan(updatedHeight, 1800)
        XCTAssertGreaterThan(measureVisibleViewportPixelFraction(in: window, scrollView: primaryScroll), 0.03)
        XCTAssertGreaterThanOrEqual(
            primaryScroll.contentOffset.y,
            updatedMaxOffsetY - 220,
            "ScrollView must stay anchored near bottom after incremental turn arrival"
        )
    }

    func testSummaryToFullSessionUpgradeRendersAllTurnsWithoutManualScroll() async throws {
        let turns = makeSampleTurns(count: 12)
        let summarySession = CockpitSession(
            workItemId: "wi_repro_summary",
            stageId: "st_repro_summary",
            callsign: "SUMM",
            title: "Summary to Full Upgrade",
            projectId: "proj_1",
            projectName: "armil",
            status: .readyReview,
            turns: Array(turns.suffix(2)),
            hasMoreHistory: true
        )
        let fullSession = CockpitSession(
            workItemId: "wi_repro_summary",
            stageId: "st_repro_summary",
            callsign: "SUMM",
            title: "Summary to Full Upgrade",
            projectId: "proj_1",
            projectName: "armil",
            status: .readyReview,
            turns: turns,
            hasMoreHistory: false
        )

        let tempCacheDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("armil-repro-sum-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempCacheDir) }

        let mockAPI = DelayedSessionMockAPI(delayNanoseconds: 300_000_000, fullSession: fullSession)
        let appState = AppState(
            api: mockAPI,
            keychain: InMemoryKeychainStore(),
            snapshotCache: SnapshotCacheStore(fileURL: tempCacheDir.appendingPathComponent("snap.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: tempCacheDir)
        )
        appState.validatedEndpoint = try EndpointValidator.validate("http://127.0.0.1:4100")
        appState.credentials = StoredCredentials(
            endpointOrigin: "http://127.0.0.1:4100",
            token: "aos_dev_test",
            deviceId: "d1",
            deviceName: "Sim"
        )
        appState.snapshot = CockpitSnapshot(sessions: [summarySession])

        let rootView = NavigationStack {
            LiveChatView(workItemId: "wi_repro_summary")
                .environment(appState)
                .environment(\.armilLanguage, .zhHans)
        }

        let (window, host) = try mountInActiveWindow(rootView)
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        try await Task.sleep(nanoseconds: 900_000_000)
        host.view.layoutIfNeeded()

        let scrollViews = collectScrollViews(in: host.view)
            .filter { $0.bounds.height > 200 && $0.bounds.width > 200 }
        let primaryScroll = try XCTUnwrap(scrollViews.max(by: { $0.bounds.height < $1.bounds.height }))
        XCTAssertGreaterThan(primaryScroll.contentSize.height, 1800)
        XCTAssertGreaterThan(measureVisibleViewportPixelFraction(in: window, scrollView: primaryScroll), 0.03)
    }

    private func collectScrollViews(in view: UIView) -> [UIScrollView] {
        var found: [UIScrollView] = []
        if let sv = view as? UIScrollView {
            found.append(sv)
        }
        for sub in view.subviews {
            found.append(contentsOf: collectScrollViews(in: sub))
        }
        return found
    }

    /// Captures the actual on-screen pixels inside `scrollView`'s visible viewport rect on `window`
    /// (avoiding UIScrollView's shifted bounds.origin) and returns the fraction of non-background pixels.
    private func measureVisibleViewportPixelFraction(in window: UIWindow, scrollView: UIScrollView) -> Double {
        let windowSize = window.bounds.size
        guard windowSize.width > 10, windowSize.height > 10 else { return 0 }
        let rectInWindow = scrollView.convert(scrollView.bounds, to: window)
            .intersection(window.bounds)
        guard rectInWindow.width > 20, rectInWindow.height > 20 else { return 0 }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: windowSize, format: format)
        let image = renderer.image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        guard let cg = image.cgImage,
              let data = cg.dataProvider?.data,
              let ptr = CFDataGetBytePtr(data) else {
            return 0
        }
        let width = cg.width
        let height = cg.height
        let bytesPerRow = cg.bytesPerRow
        let bytesPerPixel = max(4, cg.bitsPerPixel / 8)

        let minX = max(2, Int(rectInWindow.minX) + 4)
        let maxX = min(width - 2, Int(rectInWindow.maxX) - 4)
        let minY = max(2, Int(rectInWindow.minY) + 4)
        let maxY = min(height - 2, Int(rectInWindow.maxY) - 4)
        guard maxX > minX, maxY > minY else { return 0 }

        // Reference canvas background color from top-left pixel inside viewport
        let refOffset = minY * bytesPerRow + minX * bytesPerPixel
        let bgR = Int(ptr[refOffset])
        let bgG = Int(ptr[refOffset + 1])
        let bgB = Int(ptr[refOffset + 2])

        var sampled = 0
        var nonBg = 0
        for y in stride(from: minY, to: maxY, by: 4) {
            for x in stride(from: minX, to: maxX, by: 4) {
                let offset = y * bytesPerRow + x * bytesPerPixel
                let dr = abs(Int(ptr[offset]) - bgR)
                let dg = abs(Int(ptr[offset + 1]) - bgG)
                let db = abs(Int(ptr[offset + 2]) - bgB)
                sampled += 1
                if dr + dg + db > 18 {
                    nonBg += 1
                }
            }
        }
        return sampled > 0 ? Double(nonBg) / Double(sampled) : 0
    }
}
#endif
