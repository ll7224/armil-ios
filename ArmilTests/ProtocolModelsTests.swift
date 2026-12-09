import XCTest
#if canImport(ArmilCore)
@testable import ArmilCore
#else
@testable import Armil
#endif

final class ProtocolModelsTests: XCTestCase {
    func testDecodesCockpitSnapshotFixture() throws {
        let json = """
        {
          "projects": [
            { "id": "proj_armil", "name": "armil", "path": "/Users/Apple/code/armil", "isGitRepo": true },
            { "id": "proj_notes", "name": "notes", "isGitRepo": false }
          ],
          "agents": [
            {
              "id": "local-claude",
              "name": "Claude",
              "models": [
                { "id": "claude-opus-4-6", "label": "Claude Opus 4.6", "supportedEfforts": ["low", "medium", "high"], "defaultEffort": "high" }
              ],
              "accounts": ["personal@mac"]
            }
          ],
          "sessions": [
            {
              "workItemId": "wi_01",
              "stageId": "st_01",
              "callsign": "K7M4",
              "title": "Add Tailscale IPv6 validator",
              "projectId": "proj_armil",
              "projectName": "armil",
              "status": "ready_review",
              "attempts": 3,
              "agentId": "local-claude",
              "model": "claude-opus-4-6",
              "effort": "high",
              "permissionMode": "auto",
              "workspaceMode": "worktree",
              "collaborationEnabled": true,
              "worktreeApplied": false,
              "diffSummary": { "filesChanged": 2, "insertions": 84, "deletions": 12 },
              "turns": [
                {
                  "round": 1,
                  "summary": "Implemented EndpointValidator",
                  "events": [
                    { "id": "ev1", "kind": "user", "text": "Implement IPv6 support" },
                    { "id": "ev2", "kind": "assistant", "text": "Done and verified." }
                  ]
                }
              ],
              "hasMoreHistory": true
            }
          ]
        }
        """

        let snapshot = try JSONDecoder().decode(CockpitSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(snapshot.projects.count, 2)
        XCTAssertFalse(snapshot.projects[1].isGitRepo)
        XCTAssertEqual(snapshot.agents.first?.models.first?.supportedEfforts, ["low", "medium", "high"])
        XCTAssertEqual(snapshot.sessions.count, 1)

        let session = try XCTUnwrap(snapshot.sessions.first)
        XCTAssertEqual(session.callsign, "K7M4")
        XCTAssertEqual(session.status, .readyReview)
        XCTAssertEqual(session.workspaceMode, .worktree)
        XCTAssertEqual(session.diffSummary?.filesChanged, 2)
        XCTAssertTrue(session.hasMoreHistory)
    }

    func testMapsErrorEnvelopesIncluding401Revoked409And429() {
        let revokedData = Data(#"{"error":"Token revoked from desktop","code":"DEVICE_TOKEN_REVOKED"}"#.utf8)
        let revokedErr = URLSessionAPIClient.mapHTTPError(statusCode: 401, data: revokedData)
        XCTAssertEqual(revokedErr, .deviceTokenRevoked(message: "Token revoked from desktop"))
        XCTAssertTrue(revokedErr.isRevokedOrUnauthorized)

        let conflictData = Data(#"{"error":"Stale attempt","code":"PAIRING_CODE_EXPIRED"}"#.utf8)
        let conflictErr = URLSessionAPIClient.mapHTTPError(statusCode: 409, data: conflictData)
        XCTAssertEqual(conflictErr, .conflict(message: "Stale attempt", code: "PAIRING_CODE_EXPIRED"))
        XCTAssertTrue(conflictErr.isConflict)

        let rateLimitData = Data(#"{"error":"Slow down","code":"RATE_LIMITED"}"#.utf8)
        let rateErr = URLSessionAPIClient.mapHTTPError(statusCode: 429, data: rateLimitData)
        XCTAssertEqual(rateErr, .rateLimited(message: "Slow down", code: "RATE_LIMITED"))
    }

    func testParsesSSEFramesAndComments() {
        var parser = SSEParser()
        XCTAssertNil(parser.feedLine(": heartbeat"))
        XCTAssertNil(parser.feedLine("id: 42"))
        XCTAssertNil(parser.feedLine("event: session.updated"))
        XCTAssertNil(parser.feedLine("data: {\"workItemId\":\"wi_01\"}"))
        let event = parser.feedLine("")
        XCTAssertEqual(
            event,
            SSEEvent(id: "42", event: "session.updated", data: "{\"workItemId\":\"wi_01\"}")
        )
    }

    func testDecodesFlexibleMacCoreModelAndSessionAliases() throws {
        let json = """
        {
          "projects": [
            { "projectId": "p1", "title": "armil", "rootPath": "/tmp/armil" }
          ],
          "agents": [
            {
              "agentId": "local-codex",
              "label": "Codex",
              "models": [
                { "value": "gpt-5.4", "label": "GPT-5.4", "efforts": ["low", "medium", "high"] },
                "o3-mini"
              ]
            }
          ],
          "items": [
            {
              "id": "wi_99",
              "currentStageId": "st_99",
              "summary": "Fix model decoding",
              "state": "running",
              "attempt": 2,
              "engineId": "local-codex",
              "modelId": "gpt-5.4"
            }
          ]
        }
        """

        let snapshot = try JSONDecoder().decode(CockpitSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(snapshot.projects.first?.id, "p1")
        XCTAssertEqual(snapshot.agents.first?.models.count, 2)
        XCTAssertEqual(snapshot.agents.first?.models[0].id, "gpt-5.4")
        XCTAssertEqual(snapshot.agents.first?.models[0].supportedEfforts, ["low", "medium", "high"])
        XCTAssertEqual(snapshot.agents.first?.models[1].id, "o3-mini")
        XCTAssertEqual(snapshot.sessions.first?.workItemId, "wi_99")
        XCTAssertEqual(snapshot.sessions.first?.stageId, "st_99")
        XCTAssertEqual(snapshot.sessions.first?.status, .running)
    }

    func testDecodesRealMacCoreNestedWorkItemStageSessionPayload() throws {
        let json = """
        {
          "projects": [
            { "id": "armil", "name": "armil", "gitRoot": "/Users/Apple/code/armil", "isGitRepo": true }
          ],
          "agents": [
            {
              "id": "local-agy",
              "engine": "agy",
              "models": [
                { "value": "gemini-4-neon", "label": "Gemini 4 Neon", "supportedEfforts": ["low", "medium", "high", "xhigh"], "defaultEffort": "high" }
              ]
            }
          ],
          "items": [
            {
              "workItem": {
                "id": "d86e51f3-5ed5-4202-af4c-317905ac25f7",
                "title": "目前项目中哪些spec可以开始执行",
                "projectId": "armil",
                "workspaceMode": "worktree",
                "permissionMode": "auto",
                "updatedAt": "2026-12-08T08:00:00Z"
              },
              "stage": {
                "id": "6b9fd472-e941-410e-88f5-066c418b80cd",
                "workItemId": "d86e51f3-5ed5-4202-af4c-317905ac25f7",
                "agentId": "local-agy",
                "attempts": 2,
                "status": "running"
              },
              "session": {
                "stageId": "6b9fd472-e941-410e-88f5-066c418b80cd",
                "attempt": 2,
                "state": "review",
                "canAccept": true,
                "permissionMode": "bypassPermissions",
                "workspace": { "mode": "worktree", "isGitRepo": true },
                "model": { "value": "gemini-4-neon", "requested": "default" },
                "effort": { "value": "high", "defaultEffort": "high" },
                "account": { "id": "host-agy", "label": "本机默认", "accountLabel": "q***@gmail.com" },
                "changes": { "files": 3, "additions": 120, "deletions": 14 },
                "history": { "hasEarlier": true, "totalRounds": 4 },
                "approvals": [
                  { "id": 1, "tool": "Bash", "detail": "git status", "status": "allowed" },
                  { "id": 2, "tool": "Bash", "detail": "git push", "status": "pending" }
                ],
                "rounds": [
                  {
                    "number": 1,
                    "inputs": [{ "seq": 1, "text": "检查进度", "at": "2026-12-08T07:50:00Z" }],
                    "steps": [{ "id": "s1", "tool": "Bash", "input": { "CommandLine": "swift test" } }],
                    "conclusion": "测试全部通过"
                  }
                ]
              }
            }
          ]
        }
        """

        let snapshot = try JSONDecoder().decode(CockpitSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(snapshot.sessions.count, 1)
        let session = try XCTUnwrap(snapshot.sessions.first)
        XCTAssertEqual(session.workItemId, "d86e51f3-5ed5-4202-af4c-317905ac25f7")
        XCTAssertEqual(session.stageId, "6b9fd472-e941-410e-88f5-066c418b80cd")
        XCTAssertEqual(session.callsign, "D86E")
        XCTAssertEqual(session.title, "目前项目中哪些spec可以开始执行")
        XCTAssertEqual(session.projectId, "armil")
        XCTAssertEqual(session.projectName, "armil")
        XCTAssertEqual(session.status, .readyReview)
        XCTAssertEqual(session.attempts, 2)
        XCTAssertEqual(session.agentId, "local-agy")
        XCTAssertEqual(session.model, "gemini-4-neon")
        XCTAssertEqual(session.effort, "high")
        XCTAssertEqual(session.account, "q***@gmail.com")
        XCTAssertEqual(session.permissionMode, .bypassPermissions)
        XCTAssertEqual(session.workspaceMode, .worktree)
        XCTAssertEqual(session.diffSummary, DiffSummary(filesChanged: 3, insertions: 120, deletions: 14))
        XCTAssertTrue(session.hasMoreHistory)
        XCTAssertEqual(session.pendingApproval?.requestId, "2")
        XCTAssertEqual(session.pendingApproval?.command, "git push")
        XCTAssertEqual(session.turns.count, 1)
        XCTAssertEqual(session.turns[0].events.map(\.kind), ["user", "tool", "assistant"])
    }

    func testDecodesFlexibleSlashCatalogShapesAndMatchesEngineAliases() throws {
        // 1. Nested `engines` dict with `commands` + `skills` and optional descriptions + leading `/`
        let enginesDictJSON = """
        {
          "engines": {
            "agy": {
              "commands": [
                { "name": "/plan", "summary": "Plan first" },
                { "command": "compact" }
              ],
              "skills": [
                { "id": "diagnose", "description": "Debug loop" }
              ]
            },
            "claude": [
              "/review",
              { "name": "cost", "hint": "Show cost" }
            ]
          }
        }
        """
        let catalog1 = try JSONDecoder().decode(SlashCatalogResponse.self, from: Data(enginesDictJSON.utf8))
        XCTAssertEqual(catalog1.commands(forAgentId: "local-agy").map(\.name), ["plan", "compact", "diagnose"])
        XCTAssertEqual(catalog1.commands(forAgentId: "local-claude").map(\.name), ["review", "cost"])

        // 2. Flat `commands` array with per-command engine + global commands
        let flatJSON = """
        {
          "commands": [
            { "name": "/status", "engine": "codex", "description": "Show status" },
            { "name": "help", "description": "General help" }
          ]
        }
        """
        let catalog2 = try JSONDecoder().decode(SlashCatalogResponse.self, from: Data(flatJSON.utf8))
        XCTAssertEqual(catalog2.commands(forAgentId: "local-codex").map(\.name), ["status", "help"])

        // 3. Direct top-level map keyed by engine name
        let topLevelMapJSON = """
        {
          "agy": [{ "name": "goal", "description": "Goal mode" }]
        }
        """
        let catalog3 = try JSONDecoder().decode(SlashCatalogResponse.self, from: Data(topLevelMapJSON.utf8))
        XCTAssertEqual(catalog3.commands(forAgentId: "local-agy").map(\.name), ["goal"])
    }

    func testDecodesRealMacCorePendingSwitchCollaborationHibernatedAndProjectIds() throws {
        let json = """
        {
          "projects": [
            { "id": "armil", "name": "armil", "isGitRepo": true }
          ],
          "agents": [
            { "id": "local-claude", "name": "Claude", "projectIds": ["armil"] },
            { "id": "local-codex", "name": "Codex", "projectIds": ["other-proj"] }
          ],
          "items": [
            {
              "workItem": { "id": "wi_handoff", "title": "Handoff & Collab", "projectId": "armil" },
              "stage": { "id": "st_handoff", "workItemId": "wi_handoff", "agentId": "local-claude", "attempts": 3 },
              "session": {
                "stageId": "st_handoff",
                "attempt": 3,
                "state": "idle",
                "hibernated": { "at": "2026-12-08T11:00:00Z" },
                "pendingSwitch": {
                  "requestId": "11111111-2222-3333-4444-555555555555",
                  "agentId": "local-codex",
                  "fromAgentId": "local-claude",
                  "note": "切到 Codex 跑单测",
                  "requestedAt": "2026-12-08T12:00:00.000Z",
                  "blocked": "worktree 正在 rebase 中",
                  "fresh": false
                },
                "collaboration": {
                  "policy": { "enabled": true },
                  "envReady": false,
                  "pendingRestartNotice": "首次热开启协作，将在本轮结束或休眠后生效"
                }
              }
            },
            {
              "workItem": { "id": "wi_nocollab", "title": "No Collab", "projectId": "armil" },
              "stage": { "id": "st_nocollab", "workItemId": "wi_nocollab", "agentId": "local-claude", "attempts": 1 },
              "session": {
                "stageId": "st_nocollab",
                "attempt": 1,
                "state": "idle"
              }
            }
          ]
        }
        """

        let snapshot = try JSONDecoder().decode(CockpitSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(snapshot.agents[0].projectIds, ["armil"])
        XCTAssertTrue(snapshot.agents[0].supports(projectId: "armil"))
        XCTAssertFalse(snapshot.agents[1].supports(projectId: "armil"))

        let s1 = try XCTUnwrap(snapshot.sessions.first(where: { $0.workItemId == "wi_handoff" }))
        XCTAssertTrue(s1.isHibernated)
        XCTAssertEqual(s1.pendingSwitch?.requestId, "11111111-2222-3333-4444-555555555555")
        XCTAssertEqual(s1.pendingSwitch?.agentId, "local-codex")
        XCTAssertEqual(s1.pendingSwitch?.fromAgentId, "local-claude")
        XCTAssertEqual(s1.pendingSwitch?.note, "切到 Codex 跑单测")
        XCTAssertEqual(s1.pendingSwitch?.blocked, "worktree 正在 rebase 中")
        XCTAssertEqual(s1.pendingSwitch?.fresh, false)
        XCTAssertTrue(s1.collaborationEnabled)
        XCTAssertEqual(s1.collaboration?.envReady, false)
        XCTAssertEqual(s1.collaboration?.pendingRestartNotice, "首次热开启协作，将在本轮结束或休眠后生效")

        let s2 = try XCTUnwrap(snapshot.sessions.first(where: { $0.workItemId == "wi_nocollab" }))
        XCTAssertNil(s2.collaboration)
        XCTAssertFalse(s2.collaborationEnabled)
        XCTAssertFalse(s2.isHibernated)
    }

    func testStrictRequestBodiesActiveDelegations409AndSessionPatchSSE() throws {
        // 1. POST /switch strict body omits nil fields
        let switchBody = URLSessionAPIClient.AgentSwitchRequestBody(
            requestId: "11111111-2222-3333-4444-555555555555",
            agentId: "local-codex",
            note: "   ",
            attachments: nil
        )
        let switchData = try JSONEncoder().encode(switchBody)
        let switchObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: switchData) as? [String: Any])
        XCTAssertEqual(Set(switchObj.keys), Set(["requestId", "agentId"]))

        // 2. PATCH /collaboration strict body ONLY sends `enabled`
        let collabData = try JSONEncoder().encode(URLSessionAPIClient.CollaborationPatchBody(enabled: true))
        let collabObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: collabData) as? [String: Any])
        XCTAssertEqual(Set(collabObj.keys), Set(["enabled"]))
        XCTAssertEqual(collabObj["enabled"] as? Bool, true)

        // 3. PATCH /collaboration response wrapped in `{ collaboration: ... }`
        let respJSON = """
        {
          "collaboration": {
            "policy": { "enabled": true },
            "envReady": false,
            "pendingRestartNotice": "本轮结束后生效"
          }
        }
        """
        let resp = try JSONDecoder().decode(CollaborationPatchResponse.self, from: Data(respJSON.utf8))
        XCTAssertEqual(resp.collaboration?.policy.enabled, true)
        XCTAssertEqual(resp.collaboration?.envReady, false)
        XCTAssertEqual(resp.collaboration?.pendingRestartNotice, "本轮结束后生效")

        // 4. 409 ACTIVE_DELEGATIONS mapping
        let conflict409 = """
        {
          "error": "存在运行中的协作子任务",
          "code": "ACTIVE_DELEGATIONS",
          "activeDelegations": [
            { "id": "del_1", "title": "补充单元测试", "agentId": "local-codex", "status": "running" }
          ]
        }
        """
        let err = URLSessionAPIClient.mapHTTPError(statusCode: 409, data: Data(conflict409.utf8))
        guard case .activeDelegationsConflict(let msg, let delegations) = err else {
            return XCTFail("Expected activeDelegationsConflict, got \(err)")
        }
        XCTAssertEqual(msg, "存在运行中的协作子任务")
        XCTAssertEqual(delegations.count, 1)
        XCTAssertEqual(delegations[0].title, "补充单元测试")

        // 5. SSE session.patch explicit null vs non-null
        let sseNullJSON = #"{"workItemId":"wi_1","collaboration":null,"pendingSwitch":null}"#
        let ssePatch = try JSONDecoder().decode(SessionPatchEventPayload.self, from: Data(sseNullJSON.utf8))
        XCTAssertEqual(ssePatch.workItemId, "wi_1")
        XCTAssertTrue(ssePatch.hasCollaborationPatch)
        XCTAssertNil(ssePatch.collaboration)
        XCTAssertTrue(ssePatch.hasPendingSwitchPatch)
        XCTAssertNil(ssePatch.pendingSwitch)
    }

    func testDecodesCollaborationDelegationsPendingApprovalsStrategyAndStrictStrategyPatch() throws {
        let json = """
        {
          "workItem": { "id": "wi_col", "title": "Collab Full", "projectId": "armil" },
          "stage": { "id": "st_col", "workItemId": "wi_col", "agentId": "local-claude", "attempts": 2 },
          "session": {
            "stageId": "st_col",
            "attempt": 2,
            "state": "running",
            "collaboration": {
              "policy": {
                "enabled": true,
                "strategy": "dual_review",
                "maxDelegationsPerChain": 3
              },
              "envReady": true,
              "paused": true,
              "chainDelegationsUsed": 3,
              "delegations": [
                {
                  "id": "del_01",
                  "childStageId": "st_child_01",
                  "attempt": 1,
                  "agentId": "local-codex",
                  "title": "复核网络层边界条件",
                  "status": "waiting_approval"
                },
                {
                  "id": "del_02",
                  "agentId": "local-agy",
                  "title": "复核 UI 布局",
                  "status": "completed",
                  "conclusion": "无阻塞问题"
                }
              ],
              "pendingApprovals": [
                {
                  "approvalId": "appr_99",
                  "childStageId": "st_child_01",
                  "attempt": 1,
                  "delegationId": "del_01",
                  "delegationTitle": "复核网络层边界条件",
                  "agentId": "local-codex",
                  "tool": "Bash",
                  "detail": "swift test"
                }
              ]
            }
          }
        }
        """

        let session = try JSONDecoder().decode(CockpitSession.self, from: Data(json.utf8))
        let collab = try XCTUnwrap(session.collaboration)
        XCTAssertTrue(collab.policy.enabled)
        XCTAssertEqual(collab.policy.strategy, .dualReview)
        XCTAssertEqual(collab.policy.maxDelegationsPerChain, 3)
        XCTAssertTrue(collab.paused)
        XCTAssertTrue(collab.limitReached)
        XCTAssertEqual(collab.delegations.count, 2)
        XCTAssertTrue(collab.delegations[0].isActive)
        XCTAssertFalse(collab.delegations[1].isActive)
        XCTAssertEqual(collab.delegations[1].summary, "无阻塞问题")
        XCTAssertEqual(collab.pendingApprovals.count, 1)
        XCTAssertEqual(collab.pendingApprovals[0].approvalId, "appr_99")
        XCTAssertEqual(collab.pendingApprovals[0].childStageId, "st_child_01")
        XCTAssertEqual(collab.pendingApprovals[0].command, "swift test")

        // Strategy-only strict PATCH body only encodes `strategy`
        let strategyBody = try JSONEncoder().encode(URLSessionAPIClient.CollaborationPatchBody(strategy: .verify))
        let strategyObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: strategyBody) as? [String: Any])
        XCTAssertEqual(Set(strategyObj.keys), Set(["strategy"]))
        XCTAssertEqual(strategyObj["strategy"] as? String, "verify")
    }

    func testDecodesUnifiedDiffsPerRoundHistoryAndResilientHostModels() throws {
        // 1. Multi-file raw unified diff + per-round diffs
        let diffJSON = """
        {
          "cumulative": {
            "patch": "diff --git a/Armil/App.swift b/Armil/App.swift\\n--- a/Armil/App.swift\\n+++ b/Armil/App.swift\\n@@ -10,3 +10,4 @@\\n let a = 1\\n-let b = 2\\n+let b = 3\\n+let c = 4\\ndiff --git a/Armil/New.swift b/Armil/New.swift\\nnew file mode 100644\\n--- /dev/null\\n+++ b/Armil/New.swift\\n@@ -0,0 +1,2 @@\\n+import Foundation\\n+let ok = true\\n"
          },
          "rounds": [
            {
              "number": 1,
              "files": [
                {
                  "filePath": "Armil/App.swift",
                  "status": "M",
                  "additions": 2,
                  "deletions": 1,
                  "patch": "@@ -10,3 +10,4 @@\\n let a = 1\\n-let b = 2\\n+let b = 3\\n+let c = 4"
                }
              ]
            }
          ]
        }
        """
        let diffs = try JSONDecoder().decode(StageDiffsResponse.self, from: Data(diffJSON.utf8))
        XCTAssertEqual(diffs.files.count, 2)
        XCTAssertEqual(diffs.files[0].path, "Armil/App.swift")
        XCTAssertEqual(diffs.files[0].insertions, 2)
        XCTAssertEqual(diffs.files[0].deletions, 1)
        XCTAssertEqual(diffs.files[0].hunks.first?.lines.count, 4)
        XCTAssertEqual(diffs.files[1].path, "Armil/New.swift")
        XCTAssertEqual(diffs.files[1].status, "added")
        XCTAssertEqual(diffs.files[1].insertions, 2)
        XCTAssertEqual(diffs.rounds.count, 1)
        XCTAssertEqual(diffs.rounds[0].files[0].status, "modified")
        XCTAssertEqual(diffs.rounds[0].files[0].hunks.count, 1)

        // 2. Mac Core `session-history` using `rounds` + `hasEarlier`
        let historyJSON = """
        {
          "rounds": [
            {
              "number": 3,
              "inputs": [{ "seq": 1, "text": "修复 diff 解析" }],
              "steps": [{ "id": "s1", "tool": "edit_file", "input": { "Path": "ProtocolModels.swift" } }],
              "conclusion": "已完成解析兼容"
            }
          ],
          "hasEarlier": true
        }
        """
        let history = try JSONDecoder().decode(SessionHistoryResponse.self, from: Data(historyJSON.utf8))
        XCTAssertTrue(history.hasMore)
        XCTAssertEqual(history.turns.count, 1)
        XCTAssertEqual(history.turns[0].round, 3)
        XCTAssertEqual(history.turns[0].events.map(\.kind), ["user", "tool", "assistant"])

        // 3. Resilient HostKeepAwakeStatus & PushRelaySettings with aliases/omitted keys
        let awake = try JSONDecoder().decode(HostKeepAwakeStatus.self, from: Data(#"{"enabled":true,"running":true,"onAcPower":false}"#.utf8))
        XCTAssertTrue(awake.supported)
        XCTAssertTrue(awake.enabled)
        XCTAssertTrue(awake.active)
        XCTAssertFalse(awake.acPower)

        let push = try JSONDecoder().decode(PushRelaySettings.self, from: Data(#"{"kind":"ntfy","redact":false,"suppressSeconds":30,"target":"https://ntfy.sh/***"}"#.utf8))
        XCTAssertEqual(push.provider, "ntfy")
        XCTAssertFalse(push.redacted)
        XCTAssertEqual(push.suppressWhenDesktopActiveSeconds, 30)
        XCTAssertEqual(push.maskedTarget, "https://ntfy.sh/***")
    }

    func testDecodesTurnAttachmentsAndUploadResponseVariants() throws {
        let historyJSON = """
        {
          "rounds": [
            {
              "number": 5,
              "inputs": [
                {
                  "seq": 1,
                  "text": "看下这张报错截图",
                  "attachments": [
                    { "id": "att_img_1", "fileName": "screenshot.png", "contentType": "image/png", "size": 48200 },
                    "att_raw_2"
                  ]
                }
              ],
              "conclusion": "已定位到问题"
            }
          ],
          "hasEarlier": false
        }
        """
        let history = try JSONDecoder().decode(SessionHistoryResponse.self, from: Data(historyJSON.utf8))
        XCTAssertEqual(history.turns.count, 1)
        let userEvent = try XCTUnwrap(history.turns[0].events.first(where: { $0.kind == "user" }))
        XCTAssertEqual(userEvent.attachments.count, 2)
        XCTAssertEqual(userEvent.attachments[0].id, "att_img_1")
        XCTAssertEqual(userEvent.attachments[0].name, "screenshot.png")
        XCTAssertTrue(userEvent.attachments[0].isImage)
        XCTAssertEqual(userEvent.attachments[0].sizeBytes, 48200)
        XCTAssertEqual(userEvent.attachments[1].id, "att_raw_2")
        XCTAssertFalse(userEvent.attachments[1].isImage)

        let upload = try JSONDecoder().decode(
            AttachmentUploadResponse.self,
            from: Data(#"{"attachmentId":"att_9","originalName":"capture.JPG","size":1204,"contentType":"image/jpeg"}"#.utf8)
        )
        XCTAssertEqual(upload.id, "att_9")
        XCTAssertEqual(upload.name, "capture.JPG")
        XCTAssertEqual(upload.sizeBytes, 1204)
        XCTAssertTrue(upload.isImage)
    }

    func testDecodesInterleavedStepsSiblingNarrativesTimelineAndConclusionDedup() throws {
        // 1. Mixed `steps[]` with tools, commentary, content-block array, thinking, and duplicate conclusion
        let mixedStepsJSON = """
        {
          "rounds": [
            {
              "number": 7,
              "inputs": [{ "seq": 1, "text": "排查空白加载问题", "at": "2026-12-09T06:40:00Z" }],
              "steps": [
                { "id": "s1", "kind": "tool", "tool": "read_file", "input": { "Path": "/Users/Apple/work/LiveChatView.swift" } },
                { "id": "s2", "kind": "tool", "tool": "run_command", "input": { "CommandLine": "swift test", "toolSummary": "Run unit tests" } },
                { "id": "m1", "kind": "commentary", "detail": "我将先构造最小复现测试。" },
                { "id": "s3", "kind": "tool", "tool": "edit_file", "input": { "Path": "/Users/Apple/work/ReproTests.swift" } },
                { "id": "m2", "role": "assistant", "content": [{ "type": "text", "text": "已编写复现测试。" }] },
                { "id": "t1", "kind": "thinking", "text": "Checking scroll anchor state" },
                { "id": "m3", "type": "text", "text": "最终结论：已修复根因。" }
              ],
              "conclusion": "最终结论：已修复根因。"
            }
          ],
          "hasEarlier": false
        }
        """
        let history = try JSONDecoder().decode(SessionHistoryResponse.self, from: Data(mixedStepsJSON.utf8))
        XCTAssertEqual(history.turns.count, 1)
        let events = history.turns[0].events
        XCTAssertEqual(events.map(\.kind), ["user", "tool", "tool", "commentary", "tool", "commentary", "thinking", "assistant"])
        XCTAssertEqual(events[1].toolName, "read_file")
        XCTAssertEqual(events[2].text, "Run unit tests")
        XCTAssertEqual(events[2].detail, "swift test")
        XCTAssertEqual(events[3].text, "我将先构造最小复现测试。")
        XCTAssertEqual(events[5].text, "已编写复现测试。")
        XCTAssertEqual(events[7].text, "最终结论：已修复根因。")

        // 2. Sibling `notes[]` interleaved via `afterStep` inside Mac Core nested session
        let siblingNotesJSON = """
        {
          "workItem": { "id": "wi_mix", "title": "Interleaved round", "projectId": "armil" },
          "stage": { "id": "st_mix", "workItemId": "wi_mix", "agentId": "local-agy", "attempts": 1 },
          "session": {
            "stageId": "st_mix",
            "attempt": 1,
            "state": "running",
            "rounds": [
              {
                "number": 1,
                "inputs": [{ "seq": 1, "text": "开始排查" }],
                "steps": [
                  { "id": "st0", "tool": "read_file", "detail": "LiveChatView.swift" },
                  { "id": "st1", "tool": "run_command", "command": "xcodebuild test" }
                ],
                "notes": [
                  { "id": "n0", "afterStep": 0, "text": "读完代码，准备跑测试。" },
                  { "id": "n1", "afterStep": 1, "text": "测试运行中，正在收集结果。" }
                ]
              }
            ]
          }
        }
        """
        let session = try JSONDecoder().decode(CockpitSession.self, from: Data(siblingNotesJSON.utf8))
        XCTAssertEqual(session.turns.count, 1)
        XCTAssertEqual(session.turns[0].events.map(\.kind), ["user", "tool", "commentary", "tool", "commentary"])
        XCTAssertEqual(session.turns[0].events[2].text, "读完代码，准备跑测试。")
        XCTAssertEqual(session.latestAssistantPreview, "测试运行中，正在收集结果。")

        // 3. Unified `timeline[]` with timestamps and explicit seq ordering
        let timelineJSON = """
        {
          "rounds": [
            {
              "number": 2,
              "inputs": [{ "text": "核对流程" }],
              "timeline": [
                { "id": "a1", "kind": "tool", "tool": "grep_search", "detail": "FoldableTurnRow" },
                { "id": "a2", "tool": "say", "text": "已定位折叠逻辑。" },
                { "id": "a3", "kind": "error", "text": "模拟器超时" }
              ],
              "conclusion": "已切回真机验证。"
            }
          ]
        }
        """
        let timelineResp = try JSONDecoder().decode(SessionHistoryResponse.self, from: Data(timelineJSON.utf8))
        XCTAssertEqual(timelineResp.turns[0].events.map(\.kind), ["user", "tool", "commentary", "error", "assistant"])
        XCTAssertEqual(timelineResp.turns[0].events[2].text, "已定位折叠逻辑。")
    }
}
