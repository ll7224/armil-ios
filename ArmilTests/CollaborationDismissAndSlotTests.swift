import XCTest
#if canImport(ArmilCore)
@testable import ArmilCore
#else
@testable import Armil
#endif

final class CollaborationDismissAndSlotTests: XCTestCase {

    // MARK: - Helpers

    private func makeSession(
        status: SessionStatus = .idle,
        pendingApproval: PendingApproval? = nil,
        pendingQuestion: PendingQuestion? = nil,
        collaboration: SessionCollaborationState?
    ) -> CockpitSession {
        CockpitSession(
            workItemId: "wi-collab-dismiss",
            stageId: "st-collab-dismiss",
            callsign: "CLB1",
            title: "Collaboration Dismiss Test",
            projectId: "proj-1",
            projectName: "armil",
            status: status,
            attempts: 1,
            agentId: "local-claude",
            model: "claude-sonnet-4-5",
            collaboration: collaboration,
            pendingApproval: pendingApproval,
            pendingQuestion: pendingQuestion
        )
    }

    private func makeDelegation(
        id: String,
        status: String = "failed",
        chainId: String = "chain-1",
        revision: Int = 1,
        recoveries: Int = 2,
        hold: String? = nil,
        waived: Bool? = nil,
        faultKind: SessionFaultKind? = nil,
        deliveredToParent: Bool? = false
    ) -> CollaborationDelegation {
        CollaborationDelegation(
            id: id,
            childStageId: "child-\(id)",
            chainId: chainId,
            attempt: 1,
            agentId: "local-codex",
            engine: "codex",
            mode: "readonly",
            title: "Subtask \(id)",
            status: status,
            deliveredToParent: deliveredToParent,
            faultKind: faultKind,
            task: CollaborationTask(
                revision: revision,
                runNo: 1,
                attemptNo: 1,
                recoveries: recoveries,
                owner: "agent",
                origin: "review",
                hold: hold,
                waived: waived,
                lastFault: faultKind
            )
        )
    }

    // MARK: - 1. `blockedDelegationIds` Codable & Legacy Core Fallback

    func testBlockedDelegationIdsCodableAndLegacyFallbackDerivation() throws {
        // New Core JSON with explicit `blockedDelegationIds` & `consecutiveFailures`
        let newCoreJSON = """
        {
          "policy": { "enabled": true, "version": 3, "strategy": "verify", "maxDelegationsPerChain": 6 },
          "activeChainId": "chain-42",
          "activeChainLimit": 6,
          "chainDelegationsUsed": 2,
          "blockedReason": "rate_limited",
          "blockedDetail": "Codex 额度已耗尽",
          "blockedDelegationIds": ["d_quota_1", "  ", "d_quota_2"],
          "consecutiveFailures": 2,
          "delegations": [],
          "pendingApprovals": []
        }
        """
        let decoded = try JSONDecoder().decode(SessionCollaborationState.self, from: Data(newCoreJSON.utf8))
        XCTAssertEqual(decoded.blockedDelegationIds, ["d_quota_1", "d_quota_2"])
        XCTAssertEqual(decoded.consecutiveFailures, 2)
        XCTAssertEqual(decoded.effectiveBlockedDelegationIds(), ["d_quota_1", "d_quota_2"])

        // Round-trip encode preserves `blockedDelegationIds`
        let reEncoded = try JSONEncoder().encode(decoded)
        let roundTripped = try JSONDecoder().decode(SessionCollaborationState.self, from: reEncoded)
        XCTAssertEqual(roundTripped.blockedDelegationIds, ["d_quota_1", "d_quota_2"])
        XCTAssertEqual(roundTripped.consecutiveFailures, 2)

        // Legacy Core JSON without `blockedDelegationIds` falls back cleanly to deriving from `delegations`
        let legacyCollab = SessionCollaborationState(
            policy: SessionCollaborationPolicy(enabled: true, version: 3, strategy: .verify, maxDelegationsPerChain: 6),
            activeChainId: "chain-legacy",
            blockedReason: "rate_limited",
            blockedDelegationIds: nil,
            delegations: [
                makeDelegation(id: "d_ok", status: "completed", deliveredToParent: true),
                makeDelegation(id: "d_waived", status: "rate_limited", waived: true, faultKind: .quota),
                makeDelegation(id: "d_v3_quota", status: "failed", hold: "额度耗尽，等待改派", faultKind: .quota),
            ]
        )
        XCTAssertNil(legacyCollab.blockedDelegationIds)
        XCTAssertEqual(legacyCollab.effectiveBlockedDelegationIds(), ["d_v3_quota"])

        let legacyFailures = SessionCollaborationState(
            policy: SessionCollaborationPolicy(enabled: true, version: 3, strategy: .verify, maxDelegationsPerChain: 6),
            blockedReason: "consecutive_failures",
            blockedDelegationIds: nil,
            delegations: [
                makeDelegation(id: "d_f1", status: "failed"),
                makeDelegation(id: "d_f2", status: "completed", deliveredToParent: true),
            ]
        )
        XCTAssertEqual(legacyFailures.effectiveBlockedDelegationIds(), ["d_f1"])
    }

    // MARK: - 2. Strict `/collaboration/dismiss` Wire Encoding & `resumeParent` Policy

    func testDismissRequestStrictWireEncodingAndResumeParentRules() throws {
        // `resumeParent` true ONLY for consecutive_failures / rate_limited when parent is idle
        XCTAssertTrue(CollaborationDismissRequest.shouldResumeParent(kind: .consecutiveFailures, parentStatus: .idle))
        XCTAssertTrue(CollaborationDismissRequest.shouldResumeParent(kind: .consecutiveFailures, parentStatus: .readyReview))
        XCTAssertFalse(CollaborationDismissRequest.shouldResumeParent(kind: .consecutiveFailures, parentStatus: .running))

        XCTAssertTrue(CollaborationDismissRequest.shouldResumeParent(kind: .rateLimited, parentStatus: .idle))
        XCTAssertFalse(CollaborationDismissRequest.shouldResumeParent(kind: .rateLimited, parentStatus: .running))

        XCTAssertFalse(CollaborationDismissRequest.shouldResumeParent(kind: .limitReached, parentStatus: .idle))
        XCTAssertFalse(CollaborationDismissRequest.shouldResumeParent(kind: .loopDetected, parentStatus: .idle))
        XCTAssertFalse(CollaborationDismissRequest.shouldResumeParent(kind: .heldTasks, parentStatus: .idle))

        // Strict JSON body omits nil / blank optional fields and emits only contract keys
        let req = CollaborationDismissRequest(
            kind: .consecutiveFailures,
            delegationIds: ["d_1", "  "],
            reason: "   ",
            resumeParent: true
        )
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(req)) as? [String: Any])
        XCTAssertEqual(Set(obj.keys), Set(["kind", "delegationIds", "resumeParent"]))
        XCTAssertEqual(obj["kind"] as? String, "consecutive_failures")
        XCTAssertEqual(obj["delegationIds"] as? [String], ["d_1"])
        XCTAssertEqual(obj["resumeParent"] as? Bool, true)
        XCTAssertNil(obj["reason"])
    }

    // MARK: - 3. Single-Slot Mutual Exclusion (P0 > P1 > P2) & No Fallback to P2 on P1 Collapse

    func testSingleSlotMutexPreventsStackingHidesP2WhileRunningAndNeverFallsBackToP2WhenP1Collapsed() {
        let failedDel = makeDelegation(id: "d_fail_1", status: "failed", revision: 2)
        let collabWithP1AndGap = SessionCollaborationState(
            deliveryGap: "仍有 1 项复核未完成交付",
            policy: SessionCollaborationPolicy(enabled: true, version: 3, strategy: .verify, maxDelegationsPerChain: 6),
            activeChainId: "chain-1",
            activeChainLimit: 6,
            paused: true,
            blockedReason: "consecutive_failures",
            blockedDetail: "子任务连续失败 2 次",
            blockedDelegationIds: ["d_fail_1"],
            consecutiveFailures: 2,
            chainDelegationsUsed: 2,
            delegations: [failedDel]
        )
        let idleSession = makeSession(status: .idle, collaboration: collabWithP1AndGap)

        // 1. P1 wins over P2 deliveryGap (single slot only, never stacked)
        let slot1 = ComposerCollaborationSlotPolicy.resolve(session: idleSession, language: .zhHans)
        guard case .p1Notice(let p1Model) = slot1 else {
            return XCTFail("Expected .p1Notice, got \(slot1)")
        }
        XCTAssertEqual(p1Model.kind, .consecutiveFailures)
        XCTAssertEqual(p1Model.quotaText, "2/6")
        XCTAssertTrue(p1Model.canCollapseLocally)
        XCTAssertFalse(p1Model.usesSoftAlertBorder)

        // 2. Collapsing P1 via `×` yields `.none` (zero height) and NEVER falls back to P2 deliveryGap!
        let collapsedSlot = ComposerCollaborationSlotPolicy.resolve(
            session: idleSession,
            dismissedFingerprints: [p1Model.fingerprint],
            language: .zhHans
        )
        XCTAssertEqual(collapsedSlot, .none, "Collapsing P1 must produce zero height and NEVER expose P2 deliveryGap")

        // 3. P0 pending approval overrides both P1 and P2
        let sessionWithP0 = makeSession(
            status: .waitingApproval,
            pendingApproval: PendingApproval(requestId: "req-1", toolName: "bash", command: "rm -rf /tmp/x"),
            collaboration: collabWithP1AndGap
        )
        let p0Slot = ComposerCollaborationSlotPolicy.resolve(session: sessionWithP0, language: .zhHans)
        guard case .p0Actions(let p0Items) = p0Slot else {
            return XCTFail("Expected P0 actions to beat P1/P2, got \(p0Slot)")
        }
        XCTAssertEqual(p0Items.count, 1)

        // 4. Pure P2 deliveryGap: hidden while main session is `.running`, visible when idle
        let pureGapCollab = SessionCollaborationState(
            deliveryGap: "交付复核失败，需补齐或放弃",
            policy: SessionCollaborationPolicy(enabled: true, version: 3, strategy: .verify, maxDelegationsPerChain: 6),
            activeChainId: "chain-2",
            delegations: [failedDel]
        )
        let runningGapSession = makeSession(status: .running, collaboration: pureGapCollab)
        XCTAssertEqual(
            ComposerCollaborationSlotPolicy.resolve(session: runningGapSession, language: .zhHans),
            .none,
            "Static P2 deliveryGap must auto-hide while main agent is running"
        )

        let idleGapSession = makeSession(status: .idle, collaboration: pureGapCollab)
        guard case .p2DeliveryGap(let gapModel) = ComposerCollaborationSlotPolicy.resolve(session: idleGapSession, language: .zhHans) else {
            return XCTFail("Expected .p2DeliveryGap when idle with no P0/P1")
        }
        XCTAssertEqual(gapModel.summary, "交付复核失败，需补齐或放弃")
        XCTAssertEqual(gapModel.unwaivedFailedDelegationIds, ["d_fail_1"])

        // Collapsing P2 via `×` yields `.none`
        XCTAssertEqual(
            ComposerCollaborationSlotPolicy.resolve(
                session: idleGapSession,
                dismissedFingerprints: [gapModel.fingerprint],
                language: .zhHans
            ),
            .none
        )
    }

    // MARK: - 4. Local Fingerprint Stability & Auto-Resurface on State Changes

    func testLocalCollapseFingerprintStaysHiddenOnSameStateAndResurfacesOnRevisionOrQuotaChange() {
        // A. `consecutive_failures` revision / failure count change resurfaces
        let delRev1 = makeDelegation(id: "d_1", status: "failed", revision: 1)
        let collabRev1 = SessionCollaborationState(
            policy: SessionCollaborationPolicy(enabled: true, version: 3, strategy: .verify, maxDelegationsPerChain: 6),
            activeChainId: "chain-a",
            blockedReason: "consecutive_failures",
            blockedDelegationIds: ["d_1"],
            consecutiveFailures: 2,
            delegations: [delRev1]
        )
        guard case .p1Notice(let firstNotice) = ComposerCollaborationSlotPolicy.resolve(
            session: makeSession(status: .idle, collaboration: collabRev1),
            language: .zhHans
        ) else {
            return XCTFail("Expected P1 consecutive_failures")
        }
        let dismissed: Set<String> = [firstNotice.fingerprint]

        // Identical SSE refresh -> stays collapsed
        XCTAssertEqual(
            ComposerCollaborationSlotPolicy.resolve(
                session: makeSession(status: .idle, collaboration: collabRev1),
                dismissedFingerprints: dismissed,
                language: .zhHans
            ),
            .none
        )

        // Revision bumps 1 -> 2 -> fingerprint changes -> auto-resurfaces!
        let delRev2 = makeDelegation(id: "d_1", status: "failed", revision: 2)
        let collabRev2 = SessionCollaborationState(
            policy: collabRev1.policy,
            activeChainId: "chain-a",
            blockedReason: "consecutive_failures",
            blockedDelegationIds: ["d_1"],
            consecutiveFailures: 2,
            delegations: [delRev2]
        )
        guard case .p1Notice(let resurfacedRev) = ComposerCollaborationSlotPolicy.resolve(
            session: makeSession(status: .idle, collaboration: collabRev2),
            dismissedFingerprints: dismissed,
            language: .zhHans
        ) else {
            return XCTFail("Expected banner to auto-resurface on delegation revision change")
        }
        XCTAssertNotEqual(resurfacedRev.fingerprint, firstNotice.fingerprint)

        // New failing delegation appears -> auto-resurfaces!
        let collabNewDel = SessionCollaborationState(
            policy: collabRev1.policy,
            activeChainId: "chain-a",
            blockedReason: "consecutive_failures",
            blockedDelegationIds: ["d_1", "d_2"],
            consecutiveFailures: 3,
            delegations: [delRev1, makeDelegation(id: "d_2", status: "failed", revision: 1)]
        )
        guard case .p1Notice(let resurfacedNew) = ComposerCollaborationSlotPolicy.resolve(
            session: makeSession(status: .idle, collaboration: collabNewDel),
            dismissedFingerprints: dismissed,
            language: .zhHans
        ) else {
            return XCTFail("Expected banner to auto-resurface when a new abnormal delegation appears")
        }
        XCTAssertNotEqual(resurfacedNew.fingerprint, firstNotice.fingerprint)

        // B. `limit_reached`: 6/6 collapsed -> extended to 12 and hit 12/12 -> auto-resurfaces!
        let limit6 = SessionCollaborationState(
            policy: SessionCollaborationPolicy(enabled: true, version: 3, strategy: .auto, maxDelegationsPerChain: 6),
            activeChainId: "chain-lim",
            activeChainLimit: 6,
            limitReached: true,
            blockedReason: "limit_reached",
            chainDelegationsUsed: 6
        )
        guard case .p1Notice(let limNotice6) = ComposerCollaborationSlotPolicy.resolve(
            session: makeSession(status: .idle, collaboration: limit6),
            language: .zhHans
        ) else {
            return XCTFail("Expected limit_reached banner")
        }
        XCTAssertTrue(limNotice6.fingerprint.contains("6/6"))

        let limit12 = SessionCollaborationState(
            policy: SessionCollaborationPolicy(enabled: true, version: 3, strategy: .auto, maxDelegationsPerChain: 12),
            activeChainId: "chain-lim",
            activeChainLimit: 12,
            limitReached: true,
            blockedReason: "limit_reached",
            chainDelegationsUsed: 12
        )
        guard case .p1Notice(let limNotice12) = ComposerCollaborationSlotPolicy.resolve(
            session: makeSession(status: .idle, collaboration: limit12),
            dismissedFingerprints: [limNotice6.fingerprint],
            language: .zhHans
        ) else {
            return XCTFail("Expected limit_reached to resurface after extending limit and hitting 12/12")
        }
        XCTAssertEqual(limNotice12.quotaText, "12/12")
        XCTAssertNotEqual(limNotice12.fingerprint, limNotice6.fingerprint)
    }

    // MARK: - 5. Action Mapping Across All `blockedReason` Variants & `stop_unconfirmed` Guardrail

    func testAllBlockedReasonActionMappingsAndStopUnconfirmedNonCollapsibleGuardrail() {
        let basePolicy = SessionCollaborationPolicy(enabled: true, version: 3, strategy: .verify, maxDelegationsPerChain: 6)

        // 1. `consecutive_failures` WITH `paused == true`: MUST NOT show "交回主 Agent 继续"
        let cfCollab = SessionCollaborationState(
            policy: basePolicy,
            paused: true,
            blockedReason: "consecutive_failures",
            blockedDelegationIds: ["d_cf"],
            delegations: [makeDelegation(id: "d_cf", status: "failed")]
        )
        guard case .p1Notice(let cf) = ComposerCollaborationSlotPolicy.resolve(
            session: makeSession(status: .idle, collaboration: cfCollab),
            language: .zhHans
        ) else { return XCTFail("Expected consecutive_failures P1") }
        XCTAssertEqual(cf.actions.map(\.title), ["查看 / 改派", "放弃并继续"])
        XCTAssertEqual(cf.actions[0].kind, .inspectDelegation(delegationId: "d_cf"))
        XCTAssertEqual(cf.actions[1].kind, .dismiss(kind: .consecutiveFailures, delegationIds: ["d_cf"], resumeParent: true))
        XCTAssertFalse(cf.actions.contains(where: { $0.kind == .resumeAutoFlow }))
        XCTAssertTrue(cf.canCollapseLocally)
        XCTAssertFalse(cf.usesSoftAlertBorder)

        // When parent is running, `resumeParent` MUST be false
        guard case .p1Notice(let cfRunning) = ComposerCollaborationSlotPolicy.resolve(
            session: makeSession(status: .running, collaboration: cfCollab),
            language: .zhHans
        ) else { return XCTFail("Expected consecutive_failures P1 while running") }
        XCTAssertEqual(cfRunning.actions[1].kind, .dismiss(kind: .consecutiveFailures, delegationIds: ["d_cf"], resumeParent: false))

        // 2. `rate_limited` (including v3 quota hold) routes to P1 (NOT P0 heldTask!)
        let rlCollab = SessionCollaborationState(
            policy: basePolicy,
            blockedReason: "rate_limited",
            blockedDelegationIds: ["d_quota"],
            delegations: [makeDelegation(id: "d_quota", status: "rate_limited", hold: "额度耗尽", faultKind: .quota)]
        )
        guard case .p1Notice(let rl) = ComposerCollaborationSlotPolicy.resolve(
            session: makeSession(status: .idle, collaboration: rlCollab),
            language: .zhHans
        ) else { return XCTFail("Expected rate_limited P1 instead of P0 heldTask") }
        XCTAssertEqual(rl.actions.map(\.title), ["改派其他引擎", "放弃并继续"])
        XCTAssertEqual(rl.actions[0].kind, .inspectDelegation(delegationId: "d_quota"))
        XCTAssertEqual(rl.actions[1].kind, .dismiss(kind: .rateLimited, delegationIds: ["d_quota"], resumeParent: true))
        XCTAssertTrue(rl.canCollapseLocally)
        XCTAssertFalse(rl.usesSoftAlertBorder)

        // 3. `limit_reached`
        let lrCollab = SessionCollaborationState(
            policy: basePolicy,
            activeChainLimit: 6,
            limitReached: true,
            blockedReason: "limit_reached",
            chainDelegationsUsed: 6
        )
        guard case .p1Notice(let lr) = ComposerCollaborationSlotPolicy.resolve(
            session: makeSession(status: .idle, collaboration: lrCollab),
            language: .zhHans
        ) else { return XCTFail("Expected limit_reached P1") }
        XCTAssertEqual(lr.actions.map(\.title), ["追加 6 次并继续", "不再委派"])
        XCTAssertEqual(lr.actions[0].kind, .extendLimit)
        XCTAssertEqual(lr.actions[1].kind, .dismiss(kind: .limitReached, delegationIds: [], resumeParent: false))
        XCTAssertTrue(lr.canCollapseLocally)
        XCTAssertFalse(lr.usesSoftAlertBorder)

        // 4. `loop_detected` (soft low-saturation alert border + release breaker + stop review)
        let ldCollab = SessionCollaborationState(
            policy: basePolicy,
            blockedReason: "loop_detected",
            blockedDelegationIds: ["d_loop"],
            delegations: [makeDelegation(id: "d_loop", status: "completed", deliveredToParent: false)]
        )
        guard case .p1Notice(let ld) = ComposerCollaborationSlotPolicy.resolve(
            session: makeSession(status: .idle, collaboration: ldCollab),
            language: .zhHans
        ) else { return XCTFail("Expected loop_detected P1") }
        XCTAssertEqual(ld.actions.map(\.title), ["解除循环熔断", "停止复检"])
        XCTAssertEqual(ld.actions[0].kind, .releaseLoopBreaker)
        XCTAssertEqual(ld.actions[1].kind, .dismiss(kind: .loopDetected, delegationIds: ["d_loop"], resumeParent: false))
        XCTAssertTrue(ld.canCollapseLocally)
        XCTAssertTrue(ld.usesSoftAlertBorder)

        // 5. `autoResumePaused` (ONLY when blockedReason == nil)
        let pausedIdleCollab = SessionCollaborationState(
            policy: basePolicy,
            paused: true,
            blockedReason: nil,
            delegations: [makeDelegation(id: "d_done", status: "completed", deliveredToParent: true)]
        )
        guard case .p1Notice(let pausedIdle) = ComposerCollaborationSlotPolicy.resolve(
            session: makeSession(status: .idle, collaboration: pausedIdleCollab),
            language: .zhHans
        ) else { return XCTFail("Expected autoResumePaused P1") }
        XCTAssertEqual(pausedIdle.actions.map(\.title), ["交回主 Agent 继续"])
        XCTAssertEqual(pausedIdle.actions[0].kind, .resumeAutoFlow)
        XCTAssertTrue(pausedIdle.canCollapseLocally, "Collapsible with × when no active running subtasks")

        let pausedActiveCollab = SessionCollaborationState(
            policy: basePolicy,
            paused: true,
            blockedReason: nil,
            delegations: [makeDelegation(id: "d_run", status: "running", deliveredToParent: false)]
        )
        guard case .p1Notice(let pausedActive) = ComposerCollaborationSlotPolicy.resolve(
            session: makeSession(status: .idle, collaboration: pausedActiveCollab),
            language: .zhHans
        ) else { return XCTFail("Expected autoResumePaused P1 with active subtask") }
        XCTAssertEqual(pausedActive.actions.map(\.title), ["恢复自动续跑"])
        XCTAssertFalse(pausedActive.canCollapseLocally, "Must NOT offer × collapse while active subtasks are running")

        // 6. `stop_unconfirmed` (P0 safety redline: NEVER collapsible, NEVER calls /dismiss!)
        let stopCollab = SessionCollaborationState(
            policy: basePolicy,
            blockedReason: "stop_unconfirmed",
            blockedDetail: "子进程 SIGTERM 未确认退出",
            blockedDelegationIds: ["d_stuck"],
            delegations: [makeDelegation(id: "d_stuck", status: "stop_unconfirmed")]
        )
        let stopSession = makeSession(status: .idle, collaboration: stopCollab)
        guard case .p0StopUnconfirmed(let stopBanner) = ComposerCollaborationSlotPolicy.resolve(
            session: stopSession,
            language: .zhHans
        ) else { return XCTFail("Expected P0 stop_unconfirmed") }
        XCTAssertFalse(stopBanner.canCollapseLocally)
        XCTAssertTrue(stopBanner.usesSoftAlertBorder)
        XCTAssertEqual(stopBanner.actions.map(\.title), ["查看子任务", "重试停止"])
        XCTAssertEqual(stopBanner.actions[0].kind, .inspectDelegation(delegationId: "d_stuck"))
        XCTAssertEqual(stopBanner.actions[1].kind, .retryStop(delegationId: "d_stuck"))
        XCTAssertFalse(stopBanner.actions.contains(where: {
            if case .dismiss = $0.kind { return true }
            return false
        }))
        // Even if someone passes stopBanner.fingerprint in dismissedFingerprints, P0 stop_unconfirmed MUST stay visible!
        guard case .p0StopUnconfirmed = ComposerCollaborationSlotPolicy.resolve(
            session: stopSession,
            dismissedFingerprints: [stopBanner.fingerprint],
            language: .zhHans
        ) else {
            return XCTFail("stop_unconfirmed MUST NEVER be suppressed by local dismissal")
        }
    }
}

#if canImport(UIKit) && canImport(SwiftUI) && !canImport(ArmilCore)
import SwiftUI
import UIKit

private final class DismissMockAPIClient: ArmilAPIClientProtocol, @unchecked Sendable {
    var dismissHandler: (@Sendable (String, CollaborationDismissRequest) async throws -> CollaborationPatchResponse)?
    var fetchSessionHandler: (@Sendable (String) async throws -> CockpitSession)?
    var dismissCallCount: Int = 0
    var lastDismissRequest: CollaborationDismissRequest?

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
        CockpitSnapshot()
    }
    func fetchSession(endpoint: ValidatedEndpoint, token: String, workItemId: String) async throws -> CockpitSession {
        if let fetchSessionHandler {
            return try await fetchSessionHandler(workItemId)
        }
        return CockpitSession(
            workItemId: workItemId,
            stageId: "st-1",
            callsign: "CLB1",
            title: "Session",
            projectId: "proj-1",
            projectName: "armil",
            status: .idle
        )
    }
    func fetchSessionHistory(endpoint: ValidatedEndpoint, token: String, stageId: String, beforeRound: Int) async throws -> SessionHistoryResponse {
        SessionHistoryResponse(turns: [], hasMore: false)
    }
    func fetchSlashCatalog(endpoint: ValidatedEndpoint, token: String) async throws -> SlashCatalogResponse {
        SlashCatalogResponse()
    }
    func createWorkItem(endpoint: ValidatedEndpoint, token: String, request: CreateWorkItemRequest) async throws -> CockpitSession {
        fatalError("Unused")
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
    func switchServiceTier(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int, serviceTier: String) async throws {}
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
    func patchCollaboration(endpoint: ValidatedEndpoint, token: String, stageId: String, patch: URLSessionAPIClient.CollaborationPatchBody) async throws -> CollaborationPatchResponse {
        CollaborationPatchResponse(collaboration: nil)
    }
    func setCollaborationPaused(endpoint: ValidatedEndpoint, token: String, stageId: String, paused: Bool) async throws -> CollaborationPatchResponse? { nil }
    func extendCollaborationLimit(endpoint: ValidatedEndpoint, token: String, stageId: String) async throws -> CollaborationPatchResponse? { nil }
    func dismissCollaboration(endpoint: ValidatedEndpoint, token: String, stageId: String, request: CollaborationDismissRequest) async throws -> CollaborationPatchResponse {
        dismissCallCount += 1
        lastDismissRequest = request
        if let dismissHandler {
            return try await dismissHandler(stageId, request)
        }
        return CollaborationPatchResponse(collaboration: SessionCollaborationState(enabled: true))
    }
    func dispatchDelegation(endpoint: ValidatedEndpoint, token: String, stageId: String, strategy: CollaborationStrategy?) async throws {}
    func cancelDelegation(endpoint: ValidatedEndpoint, token: String, delegationId: String) async throws {}
    func controlDelegation(endpoint: ValidatedEndpoint, token: String, delegationId: String, command: TaskCommand) async throws -> DelegationActionResponse {
        DelegationActionResponse()
    }
    func resolveLegacyStartApproval(endpoint: ValidatedEndpoint, token: String, delegationId: String, allow: Bool, reason: String?) async throws -> DelegationActionResponse {
        DelegationActionResponse()
    }
    func fetchDiffs(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws -> StageDiffsResponse { StageDiffsResponse() }
    func acceptStage(endpoint: ValidatedEndpoint, token: String, stageId: String, attempt: Int) async throws {}
    func applyWorktree(endpoint: ValidatedEndpoint, token: String, workItemId: String) async throws -> WorktreeApplyReceipt { WorktreeApplyReceipt(applied: true) }
    func fetchKeepAwake(endpoint: ValidatedEndpoint, token: String) async throws -> HostKeepAwakeStatus {
        HostKeepAwakeStatus(supported: true, enabled: false, active: false, acPower: true)
    }
    func setKeepAwake(endpoint: ValidatedEndpoint, token: String, enabled: Bool) async throws -> HostKeepAwakeStatus {
        HostKeepAwakeStatus(supported: true, enabled: enabled, active: enabled, acPower: true)
    }
    func fetchPushRelay(endpoint: ValidatedEndpoint, token: String) async throws -> PushRelaySettings { PushRelaySettings() }
    func updatePushRelay(endpoint: ValidatedEndpoint, token: String, patch: PushRelayPatchRequest) async throws -> PushRelaySettings { PushRelaySettings() }
    func sendTestPush(endpoint: ValidatedEndpoint, token: String) async throws {}
}

@MainActor
final class CollaborationDismissAppStateAndVisualTests: XCTestCase {
    private func makeAppState(api: DismissMockAPIClient, session: CockpitSession) throws -> AppState {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("armil-dismiss-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stored = StoredCredentials(
            endpointOrigin: "https://mac.tail1234.ts.net",
            token: "tok_test",
            deviceId: "dev_1",
            deviceName: "iPhone",
            hostName: "Mac"
        )
        let state = AppState(
            api: api,
            keychain: InMemoryKeychainStore(initial: stored),
            snapshotCache: SnapshotCacheStore(fileURL: dir.appendingPathComponent("snap.json")),
            sessionDetailCache: SessionDetailCache(directoryURL: dir.appendingPathComponent("details", isDirectory: true)),
            draftStore: ChatDraftStore(defaults: UserDefaults(suiteName: "armil.dismiss.\(UUID().uuidString)")!, storageKey: "d"),
            pendingAttachmentStore: PendingAttachmentDraftStore(baseDirectoryURL: dir.appendingPathComponent("att", isDirectory: true))
        )
        state.credentials = stored
        state.validatedEndpoint = try EndpointValidator.validateStoredEndpoint(stored.endpointOrigin)
        state.hasValidatedCurrentSession = true
        state.rootRoute = .cockpit
        state.snapshot = CockpitSnapshot(sessions: [session])
        return state
    }

    func testAppStateDismissCollaborationSuccessConflictLegacy404AndStopUnconfirmedGuard() async throws {
        let basePolicy = SessionCollaborationPolicy(enabled: true, version: 3, strategy: .verify, maxDelegationsPerChain: 6)
        let failedDel = CollaborationDelegation(
            id: "d_fail",
            childStageId: "child-1",
            chainId: "chain-1",
            agentId: "local-codex",
            engine: "codex",
            mode: "readonly",
            title: "Verify diff",
            status: "failed",
            deliveredToParent: false,
            task: CollaborationTask(revision: 2, owner: "agent", origin: "review")
        )
        let blockedCollab = SessionCollaborationState(
            deliveryGap: "1 项复核失败",
            policy: basePolicy,
            activeChainId: "chain-1",
            activeChainLimit: 6,
            paused: true,
            blockedReason: "consecutive_failures",
            blockedDetail: "子任务连续失败 2 次",
            blockedDelegationIds: ["d_fail"],
            consecutiveFailures: 2,
            chainDelegationsUsed: 2,
            delegations: [failedDel]
        )
        let clearedCollab = SessionCollaborationState(
            deliveryGap: nil,
            policy: basePolicy,
            activeChainId: "chain-1",
            activeChainLimit: 6,
            paused: false,
            blockedReason: nil,
            blockedDetail: nil,
            blockedDelegationIds: nil,
            chainDelegationsUsed: 2,
            delegations: [
                CollaborationDelegation(
                    id: "d_fail",
                    childStageId: "child-1",
                    chainId: "chain-1",
                    agentId: "local-codex",
                    engine: "codex",
                    mode: "readonly",
                    title: "Verify diff",
                    status: "failed",
                    deliveredToParent: true,
                    task: CollaborationTask(revision: 3, owner: "agent", origin: "review", waived: true)
                ),
            ]
        )
        let session = CockpitSession(
            workItemId: "wi-1",
            stageId: "st-1",
            callsign: "CLB1",
            title: "Dismiss test",
            projectId: "proj-1",
            projectName: "armil",
            status: .idle,
            collaboration: blockedCollab
        )

        let api = DismissMockAPIClient()
        api.dismissHandler = { _, _ in
            CollaborationPatchResponse(collaboration: clearedCollab)
        }
        api.fetchSessionHandler = { _ in
            session.updating(status: .running, collaborationPatch: (true, clearedCollab))
        }
        let state = try makeAppState(api: api, session: session)
        defer { state.stopSSE() }

        // Before dismiss: session is in Focus Queue ("等我")
        XCTAssertNotNil(SessionPolicy.focusCardKind(for: state.session(by: "wi-1")!))

        let ok = await state.dismissCollaboration(
            session: session,
            kind: .consecutiveFailures,
            delegationIds: ["d_fail"],
            resumeParent: true
        )
        XCTAssertTrue(ok)
        XCTAssertEqual(api.dismissCallCount, 1)
        XCTAssertEqual(api.lastDismissRequest?.kind, .consecutiveFailures)
        XCTAssertEqual(api.lastDismissRequest?.delegationIds, ["d_fail"])
        XCTAssertEqual(api.lastDismissRequest?.resumeParent, true)

        // After dismiss: Focus Queue & composer slot both converge to normal!
        let updated = try XCTUnwrap(state.session(by: "wi-1"))
        XCTAssertNil(SessionPolicy.focusCardKind(for: updated))
        XCTAssertEqual(ComposerCollaborationSlotPolicy.resolve(session: updated), .none)

        // Legacy Core 404/405 -> graceful fallback to opening overview without crashing
        api.dismissHandler = { _, _ in
            throw ArmilAPIError.httpError(statusCode: 404, message: "Not found", code: nil)
        }
        var didFallback = false
        let legacyOk = await state.dismissCollaboration(
            session: session,
            kind: .limitReached,
            delegationIds: [],
            resumeParent: false,
            onFallbackOpenOverview: { didFallback = true }
        )
        XCTAssertFalse(legacyOk)
        XCTAssertTrue(didFallback)
        XCTAssertNotNil(state.transientStatusNotice)

        // 409 Conflict -> surfaces notice & refreshes
        api.dismissHandler = { _, _ in
            throw ArmilAPIError.conflict(message: "存在待审批子任务，无法一键结案", code: "PENDING_APPROVAL")
        }
        let conflictOk = await state.dismissCollaboration(
            session: session,
            kind: .consecutiveFailures,
            delegationIds: ["d_fail"],
            resumeParent: true
        )
        XCTAssertFalse(conflictOk)
        XCTAssertEqual(state.transientStatusNotice, "存在待审批子任务，无法一键结案")

        // `stop_unconfirmed` safety redline -> MUST NOT even hit the network!
        let callsBeforeStop = api.dismissCallCount
        let stopSession = session.updating(
            collaborationPatch: (
                true,
                SessionCollaborationState(
                    policy: basePolicy,
                    blockedReason: "stop_unconfirmed",
                    blockedDelegationIds: ["d_stuck"],
                    delegations: [
                        CollaborationDelegation(id: "d_stuck", title: "Stuck", status: "stop_unconfirmed")
                    ]
                )
            )
        )
        let stopOk = await state.dismissCollaboration(
            session: stopSession,
            kind: .consecutiveFailures,
            delegationIds: ["d_stuck"],
            resumeParent: true
        )
        XCTAssertFalse(stopOk)
        XCTAssertEqual(api.dismissCallCount, callsBeforeStop, "stop_unconfirmed MUST NEVER call /collaboration/dismiss")
    }

    func testSimulatorVisualSnapshotsLightDarkAndZeroHeightCollapse() async throws {
        let outDir = URL(fileURLWithPath: "/tmp/armil-sim-snapshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let basePolicy = SessionCollaborationPolicy(enabled: true, version: 3, strategy: .verify, maxDelegationsPerChain: 6)
        let sampleTurns = [
            SessionTurn(
                round: 1,
                summary: "分析完成",
                events: [
                    TurnEventItem(id: "u1", kind: "user", text: "帮我验证一下多主机和协作结案逻辑。"),
                    TurnEventItem(id: "a1", kind: "assistant", text: "已完成主要改动，正在等待只读子任务校验。"),
                ]
            ),
        ]

        let scenarios: [(String, SessionCollaborationState)] = [
            (
                "p1_consecutive_failures",
                SessionCollaborationState(
                    deliveryGap: "不应叠压显示的 deliveryGap",
                    policy: basePolicy,
                    activeChainId: "c1",
                    activeChainLimit: 6,
                    paused: true,
                    blockedReason: "consecutive_failures",
                    blockedDetail: "子任务连续失败 2 次，主 Agent 已暂停自动委派，请查看日志或改派其他模型执行以继续推进",
                    blockedDelegationIds: ["d1"],
                    consecutiveFailures: 2,
                    chainDelegationsUsed: 2,
                    delegations: [
                        CollaborationDelegation(
                            id: "d1",
                            agentId: "local-codex",
                            engine: "codex",
                            mode: "readonly",
                            title: "边界复核",
                            status: "failed",
                            deliveredToParent: false,
                            task: CollaborationTask(revision: 2, owner: "agent", origin: "review")
                        ),
                    ]
                )
            ),
            (
                "p1_limit_reached",
                SessionCollaborationState(
                    policy: basePolicy,
                    activeChainId: "c2",
                    activeChainLimit: 6,
                    limitReached: true,
                    blockedReason: "limit_reached",
                    blockedDetail: "本轮协作委派额度已用完（已达 6 次链上限）",
                    chainDelegationsUsed: 6
                )
            ),
            (
                "p1_loop_detected",
                SessionCollaborationState(
                    policy: basePolicy,
                    activeChainId: "c3",
                    activeChainLimit: 6,
                    blockedReason: "loop_detected",
                    blockedDetail: "检测到主从协作循环复检，已触发循环熔断",
                    blockedDelegationIds: ["d3"],
                    chainDelegationsUsed: 4
                )
            ),
            (
                "p0_stop_unconfirmed",
                SessionCollaborationState(
                    policy: basePolicy,
                    activeChainId: "c4",
                    activeChainLimit: 6,
                    blockedReason: "stop_unconfirmed",
                    blockedDetail: "子任务停止信号尚未确认退出，请先确认进程状态",
                    blockedDelegationIds: ["d4"],
                    chainDelegationsUsed: 1,
                    delegations: [
                        CollaborationDelegation(id: "d4", agentId: "local-codex", engine: "codex", title: "Stuck", status: "stop_unconfirmed"),
                    ]
                )
            ),
            (
                "p2_delivery_gap",
                SessionCollaborationState(
                    deliveryGap: "1 项交付复核失败尚未补齐，可查看协作或直接放弃失败项",
                    policy: basePolicy,
                    activeChainId: "c5",
                    activeChainLimit: 6,
                    chainDelegationsUsed: 1,
                    delegations: [
                        CollaborationDelegation(
                            id: "d5",
                            agentId: "local-codex",
                            engine: "codex",
                            title: "Review",
                            status: "failed",
                            deliveredToParent: false,
                            task: CollaborationTask(revision: 1, owner: "agent", origin: "review")
                        ),
                    ]
                )
            ),
        ]

        func renderPNG(view: some View, width: CGFloat, height: CGFloat, style: UIUserInterfaceStyle, fileName: String) throws {
            let colorScheme: ColorScheme = (style == .dark) ? .dark : .light
            let wrapped = view
                .frame(width: width, height: height)
                .environment(\.colorScheme, colorScheme)
            let controller = UIHostingController(rootView: wrapped)
            controller.overrideUserInterfaceStyle = style
            let scene = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first
            let window: UIWindow
            if let scene {
                window = UIWindow(windowScene: scene)
            } else {
                window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
            }
            window.frame = CGRect(x: 0, y: 0, width: width, height: height)
            window.windowLevel = .alert + 1
            window.overrideUserInterfaceStyle = style
            window.rootViewController = controller
            window.makeKeyAndVisible()
            controller.view.frame = CGRect(x: 0, y: 0, width: width, height: height)
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            controller.view.layoutIfNeeded()

            let format = UIGraphicsImageRendererFormat()
            format.scale = 2.0
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
            let image = renderer.image { _ in
                controller.view.drawHierarchy(in: CGRect(x: 0, y: 0, width: width, height: height), afterScreenUpdates: true)
            }
            if let png = image.pngData() {
                try png.write(to: outDir.appendingPathComponent(fileName))
            }
            window.isHidden = true
            window.rootViewController = nil
        }

        let api = DismissMockAPIClient()
        for (name, collab) in scenarios {
            let session = CockpitSession(
                workItemId: "wi-\(name)",
                stageId: "st-\(name)",
                callsign: "VIS1",
                title: "Visual Check",
                projectId: "proj-1",
                projectName: "armil",
                status: .idle,
                collaboration: collab,
                turns: sampleTurns
            )
            let state = try makeAppState(api: api, session: session)
            state.language = .zhHans
            defer { state.stopSSE() }

            let slot = ComposerCollaborationSlotPolicy.resolve(session: session, language: .zhHans)
            let hostView = VStack(spacing: 0) {
                CollaborationDockBar(session: session, collab: collab, onTap: {})
                Spacer(minLength: 20)
                if slot != .none {
                    ComposerAttentionSlotView(
                        session: session,
                        slot: slot,
                        onInspectDelegation: { _ in },
                        onOpenSubtasksOverview: {}
                    )
                }
                ComposerBar(
                    isAccepted: false,
                    isDisabled: false,
                    slashCommands: [],
                    text: .constant(""),
                    uploadedAttachments: .constant([]),
                    onUploadFile: { _, _, _ in nil },
                    onSendMessage: { _, _ in },
                    onInvokeSlash: { _, _ in }
                )
            }
            .background(ArmilColors.canvas)
            .environment(state)
            .environment(\.armilLanguage, .zhHans)

            // Narrow portrait iPhone (375pt) Light + Dark
            try renderPNG(view: hostView, width: 375, height: 340, style: .light, fileName: "\(name)_375_light.png")
            try renderPNG(view: hostView, width: 375, height: 340, style: .dark, fileName: "\(name)_375_dark.png")
        }

        // Also render AFTER collapsing P1 via `×` -> verify TRUE ZERO HEIGHT above ComposerBar!
        let cfSession = CockpitSession(
            workItemId: "wi-collapsed",
            stageId: "st-collapsed",
            callsign: "VIS2",
            title: "Collapsed Check",
            projectId: "proj-1",
            projectName: "armil",
            status: .idle,
            collaboration: scenarios[0].1,
            turns: sampleTurns
        )
        let collapsedState = try makeAppState(api: api, session: cfSession)
        collapsedState.language = .zhHans
        defer { collapsedState.stopSSE() }
        if case .p1Notice(let model) = ComposerCollaborationSlotPolicy.resolve(session: cfSession, language: .zhHans) {
            collapsedState.dismissCollaborationNoticeLocally(workItemId: cfSession.workItemId, fingerprint: model.fingerprint)
        }
        let resolvedAfterCollapse = ComposerCollaborationSlotPolicy.resolve(
            session: cfSession,
            dismissedFingerprints: collapsedState.dismissedCollaborationFingerprints(for: cfSession.workItemId),
            language: .zhHans
        )
        XCTAssertEqual(resolvedAfterCollapse, .none)

        let collapsedView = VStack(spacing: 0) {
            CollaborationDockBar(session: cfSession, collab: scenarios[0].1, onTap: {})
            Spacer(minLength: 20)
            if resolvedAfterCollapse != .none {
                ComposerAttentionSlotView(
                    session: cfSession,
                    slot: resolvedAfterCollapse,
                    onInspectDelegation: { _ in },
                    onOpenSubtasksOverview: {}
                )
            }
            ComposerBar(
                isAccepted: false,
                isDisabled: false,
                slashCommands: [],
                text: .constant(""),
                uploadedAttachments: .constant([]),
                onUploadFile: { _, _, _ in nil },
                onSendMessage: { _, _ in },
                onInvokeSlash: { _, _ in }
            )
        }
        .background(ArmilColors.canvas)
        .environment(collapsedState)
        .environment(\.armilLanguage, .zhHans)

        try renderPNG(view: collapsedView, width: 375, height: 340, style: .light, fileName: "p1_collapsed_zero_height_375_light.png")
    }
}
#endif
