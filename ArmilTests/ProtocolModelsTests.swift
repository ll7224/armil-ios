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

    // MARK: - IOS-MA-01 Multi-Agent Open Platform Codable & Wire Compatibility

    func testDecodesOpenMultiAgentCockpitWithDshOmpAndCustomEngines() throws {
        let json = """
        {
          "projects": [
            {
              "id": "proj_multi",
              "name": "armil",
              "gitRoot": "/Users/Apple/code/armil",
              "isGitRepo": true,
              "accountPolicies": {
                "claude-code": { "engine": "claude-code", "mode": "allowlist", "allowedAccountIds": ["acc_claude_1"] },
                "dsh": { "engine": "dsh", "mode": "allowlist", "allowedAccountIds": ["dsh_env_prod"] },
                "custom:corp-agent": { "engine": "custom:corp-agent", "mode": "inherit" }
              }
            }
          ],
          "engines": [
            {
              "engine": "omp",
              "displayName": "Oh My Pi",
              "shortName": "OMP",
              "iconKey": "omp",
              "protocol": "pi-rpc",
              "category": "community",
              "sortOrder": 30,
              "safetyTier": "L3-snapshot",
              "enabled": true,
              "installed": true,
              "routeKind": "official",
              "routeLabel": "OMP Host",
              "quotaState": "unsupported",
              "modelCount": 2,
              "capabilities": {
                "streaming": true,
                "interrupt": true,
                "nativeResume": "session-file",
                "images": "native",
                "modelSwitch": "live-rpc",
                "allowCustomModel": true,
                "effort": true,
                "serviceTier": false,
                "permissionModes": ["auto"],
                "hostApproval": "none",
                "accountPool": "host-only",
                "goalMode": "none",
                "terminalHandoff": "open-cwd",
                "collaboration": { "asParent": "cli", "asChild": true, "safetyTier": "L3-snapshot" }
              }
            },
            {
              "engine": "dsh",
              "displayName": "Doubao Shell",
              "shortName": "DSH",
              "iconKey": "dsh",
              "protocol": "acp",
              "category": "cn-domestic",
              "sortOrder": 10,
              "safetyTier": "L2-host-gate",
              "enabled": true,
              "installed": true,
              "activeAccountId": "dsh_env_prod",
              "activeAccountName": "生产配置",
              "routeKind": "api-key",
              "routeLabel": "Env Profile",
              "quotaState": "unsupported",
              "modelCount": 3,
              "accountsPreview": [
                { "id": "dsh_env_prod", "label": "生产配置", "kind": "env_profile", "status": "ready", "isDefault": true, "routeLabel": "volcengine" },
                { "id": "dsh_env_staging", "label": "预发配置", "kind": "env_profile", "status": "ready", "isDefault": false }
              ],
              "capabilities": {
                "streaming": true,
                "interrupt": true,
                "nativeResume": "session-id",
                "images": "path-fallback",
                "modelSwitch": "next-turn",
                "allowCustomModel": true,
                "effort": false,
                "serviceTier": false,
                "permissionModes": ["default", "auto", "bypassPermissions"],
                "hostApproval": "acp-host",
                "accountPool": "env-profiles",
                "goalMode": "none",
                "terminalHandoff": "open-cwd",
                "collaboration": { "asParent": "mcp", "asChild": true, "safetyTier": "L2-host-gate" }
              }
            },
            {
              "engine": "custom:corp-agent",
              "displayName": "Corp Internal Agent",
              "shortName": "Corp",
              "iconKey": "custom",
              "protocol": "future-wire-v2",
              "category": "custom",
              "sortOrder": 50,
              "safetyTier": "L4-future-tier",
              "enabled": true,
              "installed": true,
              "routeKind": "enterprise-gateway",
              "routeLabel": "Corp Gateway",
              "quotaState": "future-quota",
              "modelCount": 1,
              "capabilities": {
                "streaming": true,
                "interrupt": true,
                "nativeResume": "none",
                "images": "none",
                "modelSwitch": "restart-only",
                "allowCustomModel": true,
                "effort": false,
                "serviceTier": true,
                "permissionModes": ["auto", "futureMode"],
                "hostApproval": "acp-host",
                "accountPool": "future-pool",
                "goalMode": "none",
                "terminalHandoff": "none",
                "collaboration": { "asParent": "mcp", "asChild": true, "safetyTier": "L2-host-gate" }
              }
            }
          ],
          "agents": [
            {
              "id": "local-omp",
              "name": "Oh My Pi",
              "engine": "omp",
              "models": [
                { "value": "anthropic/claude-sonnet-4-5", "label": "Claude Sonnet 4.5", "supportedEfforts": ["low", "high"] }
              ]
            },
            {
              "id": "local-dsh",
              "name": "Doubao Shell",
              "engine": "dsh",
              "models": [
                { "value": "doubao-seed-code", "label": "Doubao Seed Code" }
              ]
            },
            {
              "id": "local-custom:corp-agent",
              "name": "Corp Internal Agent",
              "engine": "custom:corp-agent",
              "models": [
                {
                  "value": "corp-pro-1",
                  "label": "Corp Pro 1",
                  "serviceTiers": [
                    { "id": "default", "name": "Standard" },
                    { "id": "priority", "name": "Fast", "description": "Low latency" }
                  ],
                  "defaultServiceTier": "default"
                }
              ]
            }
          ],
          "items": [
            {
              "workItem": {
                "id": "wi_omp_q",
                "title": "OMP Pi-RPC Session",
                "projectId": "proj_multi",
                "requestedAgents": { "develop": "local-omp" }
              },
              "stage": {
                "id": "st_omp_q",
                "workItemId": "wi_omp_q",
                "agentId": "local-omp",
                "attempts": 1,
                "status": "running"
              },
              "session": {
                "stageId": "st_omp_q",
                "attempt": 1,
                "state": "waiting_approval",
                "permissionMode": "auto",
                "model": { "requested": "anthropic/claude-sonnet-4-5", "value": "anthropic/claude-sonnet-4-5", "source": "pi-rpc" },
                "effort": { "requested": "high", "value": "high", "supported": ["low", "high"] },
                "contextUsage": { "usedTokens": 42000, "windowTokens": 200000, "source": "pi-rpc" },
                "nativeAgents": {
                  "local-dsh": { "engine": "dsh", "nativeSessionId": "acp_sess_99", "lastUsedAt": "2026-12-11T10:00:00Z" }
                },
                "approvals": [
                  {
                    "id": "pi_ui_1",
                    "tool": "extension_ui_request",
                    "detail": "Select deploy target",
                    "status": "pending",
                    "questions": [
                      {
                        "id": "value",
                        "header": "Target",
                        "question": "Pick deployment environment",
                        "options": [
                          { "label": "staging", "description": "Pre-production" },
                          { "label": "prod", "description": "Production" }
                        ],
                        "isOther": false,
                        "isSecret": false
                      },
                      {
                        "id": "token",
                        "header": "API Key",
                        "question": "Enter release secret",
                        "isOther": true,
                        "isSecret": true
                      }
                    ]
                  }
                ],
                "rounds": [
                  {
                    "number": 1,
                    "agent": { "id": "local-dsh", "engine": "dsh" },
                    "inputs": [{ "seq": 1, "text": "Inspect build" }],
                    "conclusion": "Checked with DSH"
                  }
                ],
                "collaboration": {
                  "policy": {
                    "enabled": true,
                    "strategy": "dual_review",
                    "strategyScope": "session",
                    "reviewers": [
                      { "agentId": "local-dsh", "focus": "security" }
                    ],
                    "maxDelegationsPerChain": 6
                  },
                  "activeChainUsed": 1,
                  "activeChainLimit": 6,
                  "autoResumePaused": false,
                  "delegations": [
                    {
                      "id": "del_dsh",
                      "childStageId": "st_child_dsh",
                      "targetAgentId": "local-dsh",
                      "targetEngine": "dsh",
                      "mode": "readonly",
                      "title": "DSH 安全复核",
                      "status": "waiting_approval"
                    }
                  ],
                  "pendingApprovals": [
                    {
                      "approvalId": "ap_redline",
                      "childStageId": "st_child_dsh",
                      "childAttempt": 2,
                      "delegationId": "del_dsh",
                      "targetAgentId": "local-dsh",
                      "targetEngine": "dsh",
                      "title": "DSH 安全复核",
                      "tool": "Bash",
                      "detail": "cat ~/.ssh/id_rsa",
                      "kind": "approval",
                      "safetyHits": [
                        {
                          "code": "sensitive_credentials",
                          "label": "敏感凭据",
                          "reason": "Attempted to read SSH private key",
                          "matchedTarget": "~/.ssh/id_rsa"
                        }
                      ]
                    }
                  ]
                }
              }
            },
            {
              "workItem": {
                "id": "wi_custom",
                "title": "Custom Agent Session",
                "projectId": "proj_multi",
                "requestedAgents": { "develop": "local-custom:corp-agent" }
              },
              "stage": {
                "id": "st_custom",
                "workItemId": "wi_custom",
                "attempts": 1,
                "status": "idle"
              },
              "session": {
                "stageId": "st_custom",
                "attempt": 1,
                "state": "review",
                "model": { "requested": "corp-pro-1", "value": "corp-pro-1", "source": "future-source" },
                "serviceTier": {
                  "requested": "priority",
                  "value": "priority",
                  "supported": [
                    { "id": "default", "name": "Standard" },
                    { "id": "priority", "name": "Fast" }
                  ],
                  "state": "on",
                  "switchable": true
                }
              }
            }
          ]
        }
        """

        let snapshot = try JSONDecoder().decode(CockpitSnapshot.self, from: Data(json.utf8))

        // 1. Project accountPolicies keyed by arbitrary engine IDs
        let project = try XCTUnwrap(snapshot.projects.first)
        XCTAssertEqual(project.accountPolicies?["dsh"]?.mode, "allowlist")
        XCTAssertEqual(project.accountPolicies?["dsh"]?.allowedAccountIds, ["dsh_env_prod"])
        XCTAssertEqual(project.accountPolicies?["custom:corp-agent"]?.mode, "inherit")

        // 2. Agents enriched from `engines[]` and sorted by `sortOrder` (dsh=10, omp=30, custom=50)
        XCTAssertEqual(snapshot.agents.map(\.id), ["local-dsh", "local-omp", "local-custom:corp-agent"])
        let dshAgent = snapshot.agents[0]
        XCTAssertEqual(dshAgent.shortName, "DSH")
        XCTAssertEqual(dshAgent.iconKey, "dsh")
        XCTAssertEqual(dshAgent.protocolKind, .acp)
        XCTAssertEqual(dshAgent.resolvedSafetyTier, .l2HostGate)
        XCTAssertEqual(dshAgent.capabilities?.accountPool, .envProfiles)
        XCTAssertEqual(dshAgent.capabilities?.images, .pathFallback)
        XCTAssertEqual(dshAgent.capabilities?.goalMode, GoalModeCapability.none)
        XCTAssertEqual(dshAgent.capabilities?.collaboration.asParent, .mcp)

        let ompAgent = snapshot.agents[1]
        XCTAssertEqual(ompAgent.protocolKind, .piRpc)
        XCTAssertEqual(ompAgent.resolvedSafetyTier, .l3Snapshot)
        XCTAssertEqual(ompAgent.capabilities?.permissionModes, ["auto"])
        XCTAssertEqual(ompAgent.capabilities?.hostApproval, HostApprovalCapability.none)

        let customAgent = snapshot.agents[2]
        XCTAssertEqual(customAgent.resolvedEngine, "custom:corp-agent")
        XCTAssertEqual(customAgent.protocolKind, .other("future-wire-v2"))
        XCTAssertEqual(customAgent.resolvedSafetyTier, .other("L4-future-tier"))
        XCTAssertEqual(customAgent.capabilities?.nativeResume, NativeResumeCapability.none)
        XCTAssertEqual(customAgent.capabilities?.serviceTier, true)
        XCTAssertEqual(customAgent.models.first?.serviceTiers.map(\.id), ["default", "priority"])

        // 3. OMP session: pi-rpc source, Pi normalized questions (`isOther`, `isSecret`, `header`), nativeAgents, safetyHits
        let ompSession = try XCTUnwrap(snapshot.sessions.first(where: { $0.workItemId == "wi_omp_q" }))
        XCTAssertEqual(ompSession.modelSource, .piRpc)
        XCTAssertEqual(ompSession.effortSupported, ["low", "high"])
        XCTAssertEqual(ompSession.contextUsage?.source, .piRpc)
        XCTAssertEqual(ompSession.contextUsage?.usedTokens, 42000)
        XCTAssertNotNil(ompSession.nativeAgents["local-dsh"])
        XCTAssertEqual(ompSession.turns.first?.agentId, "local-dsh")
        XCTAssertEqual(ompSession.turns.first?.agentEngine, "dsh")

        let pendingQ = try XCTUnwrap(ompSession.pendingQuestion)
        XCTAssertEqual(pendingQ.requestId, "pi_ui_1")
        XCTAssertEqual(pendingQ.questions.count, 2)
        XCTAssertEqual(pendingQ.questions[0].header, "Target")
        XCTAssertFalse(pendingQ.questions[0].allowCustomText)
        XCTAssertFalse(pendingQ.questions[0].isSecret)
        XCTAssertEqual(pendingQ.questions[1].header, "API Key")
        XCTAssertTrue(pendingQ.questions[1].allowCustomText)
        XCTAssertTrue(pendingQ.questions[1].isSecret)

        let collab = try XCTUnwrap(ompSession.collaboration)
        XCTAssertEqual(collab.policy.strategyScope, "session")
        XCTAssertEqual(collab.policy.reviewers?.first?.agentId, "local-dsh")
        XCTAssertEqual(collab.delegations.first?.engine, "dsh")
        XCTAssertEqual(collab.delegations.first?.mode, "readonly")
        let childAppr = try XCTUnwrap(collab.pendingApprovals.first)
        XCTAssertEqual(childAppr.attempt, 2)
        XCTAssertEqual(childAppr.engine, "dsh")
        XCTAssertEqual(childAppr.safetyHits.first?.code, "sensitive_credentials")
        XCTAssertEqual(childAppr.safetyHits.first?.matchedTarget, "~/.ssh/id_rsa")

        // 4. Custom session: falls back to `workItem.requestedAgents["develop"]`, decodes unknown source & serviceTier
        let customSession = try XCTUnwrap(snapshot.sessions.first(where: { $0.workItemId == "wi_custom" }))
        XCTAssertEqual(customSession.agentId, "local-custom:corp-agent")
        XCTAssertEqual(customSession.modelSource, .other("future-source"))
        XCTAssertEqual(customSession.serviceTier?.value, "priority")
        XCTAssertEqual(customSession.serviceTier?.state, "on")
        XCTAssertEqual(customSession.serviceTier?.supported.map(\.id), ["default", "priority"])

        // 5. Open EngineKind accepts non-builtin engines without failing
        let customEngineKind = try JSONDecoder().decode(EngineKind.self, from: Data(#""local-custom:corp-agent""#.utf8))
        XCTAssertEqual(customEngineKind, .other("local-custom:corp-agent"))
        XCTAssertEqual(customEngineKind.rawValue, "local-custom:corp-agent")
    }

    func testDecodesEnginesFullViewPreflightPresetsHealthAndStrictWirePayloads() throws {
        // 1. GET /api/v1/cockpit/engines
        let enginesJSON = """
        {
          "engines": [
            {
              "engine": "claude-code",
              "displayName": "Claude Code",
              "shortName": "Claude",
              "iconKey": "claude",
              "protocol": "claude-stream",
              "sortOrder": 1,
              "safetyTier": "L1-sandbox",
              "enabled": true,
              "installed": true,
              "status": {
                "routeKind": "official",
                "routeLabel": "Anthropic OAuth",
                "quotaState": "available",
                "quota": {
                  "windows": [
                    { "label": "5H", "windowMinutes": 300, "usedPercent": 24.5, "resetsAt": "2026-12-11T15:00:00Z" }
                  ]
                },
                "modelCount": 4
              },
              "capabilities": { "accountPool": "full-isolated" },
              "accounts": [
                { "id": "acc_c1", "label": "Work", "kind": "oauth", "status": "ready", "isDefault": true, "accountLabel": "dev@corp.com" }
              ]
            },
            {
              "engine": "dsh",
              "displayName": "Doubao Shell",
              "shortName": "DSH",
              "iconKey": "dsh",
              "protocol": "acp",
              "sortOrder": 10,
              "safetyTier": "L2-host-gate",
              "enabled": true,
              "installed": true,
              "status": {
                "routeKind": "api-key",
                "routeLabel": "Env Profile",
                "quotaState": "unsupported",
                "modelCount": 2
              },
              "capabilities": { "accountPool": "env-profiles" },
              "accounts": [
                { "id": "dsh_p1", "label": "字节内网", "kind": "env_profile", "status": "ready", "isDefault": true },
                { "id": "dsh_future", "label": "Vault", "kind": "future_vault", "status": "future_state", "isDefault": false }
              ]
            }
          ]
        }
        """
        let enginesResp = try JSONDecoder().decode(CockpitEnginesResponse.self, from: Data(enginesJSON.utf8))
        XCTAssertEqual(enginesResp.engines.count, 2)
        XCTAssertEqual(enginesResp.engines[0].status?.quota?.windows.first?.usedPercent, 24.5)
        XCTAssertEqual(enginesResp.engines[1].accounts[0].kind, .envProfile)
        XCTAssertEqual(enginesResp.engines[1].accounts[1].kind, .other("future_vault"))
        XCTAssertEqual(enginesResp.engines[1].accounts[1].status, .other("future_state"))

        // 2. GET /api/v1/health (new dynamicEngines vs legacy omitted)
        let newHealth = try JSONDecoder().decode(
            HealthResponse.self,
            from: Data(#"{"ok":true,"protocolVersion":1,"capabilities":{"collaborationV2":true,"dynamicEngines":true,"mcpCollaboration":true}}"#.utf8)
        )
        XCTAssertEqual(newHealth.capabilities?.dynamicEngines, true)
        XCTAssertEqual(newHealth.capabilities?.mcpCollaboration, true)

        let legacyHealth = try JSONDecoder().decode(
            HealthResponse.self,
            from: Data(#"{"ok":true,"protocolVersion":1}"#.utf8)
        )
        XCTAssertNil(legacyHealth.capabilities)

        // 3. GET /api/v1/stages/:stageId/handoff-preflight (exact Core `HandoffPreflightResult`, no `severity` field)
        let preflightJSON = """
        {
          "mode": "inplace",
          "sourceEngine": "claude-code",
          "targetEngine": "omp",
          "nativeResumeAvailable": false,
          "forceFreshBriefing": true,
          "degradations": [
            { "code": "native_resume_unavailable", "message": "OMP 不支持原生会话续接，将自动带 16K 分层摘要原地接力" },
            { "code": "safety_tier_snapshot_only", "message": "OMP 仅提供 L3 Git 快照审计（无宿主工具审批）" }
          ],
          "noticeText": "OMP 不支持原生会话续接，将自动带 16K 分层摘要原地接力；OMP 仅提供 L3 Git 快照审计（无宿主工具审批）"
        }
        """
        let preflight = try JSONDecoder().decode(HandoffPreflightResponse.self, from: Data(preflightJSON.utf8))
        XCTAssertEqual(preflight.sourceEngine, "claude-code")
        XCTAssertEqual(preflight.targetEngine, "omp")
        XCTAssertFalse(preflight.nativeResumeAvailable)
        XCTAssertTrue(preflight.forceFreshBriefing)
        XCTAssertEqual(preflight.degradations.count, 2)
        XCTAssertEqual(preflight.degradations[0].code, "native_resume_unavailable")
        XCTAssertEqual(preflight.noticeText, "OMP 不支持原生会话续接，将自动带 16K 分层摘要原地接力；OMP 仅提供 L3 Git 快照审计（无宿主工具审批）")

        // 4. AgentSwitchResponse with degradations
        let switchResp = try JSONDecoder().decode(
            AgentSwitchResponse.self,
            from: Data(#"{"accepted":true,"pending":false,"degradations":["图片附件改以本地路径注入"]}"#.utf8)
        )
        XCTAssertEqual(switchResp.degradations, ["图片附件改以本地路径注入"])

        // 5. GET /api/v1/cockpit/collaboration-presets
        let presetsJSON = """
        {
          "presets": [
            {
              "id": "builtin-dual-sota",
              "name": "双 SOTA 复核",
              "description": "Claude + Codex 交叉验证",
              "builtin": true,
              "strategy": "dual_review",
              "defaultScope": "session",
              "slots": [
                { "engine": "claude-code", "focus": "architecture" },
                { "engine": "codex", "focus": "edge-cases" }
              ]
            },
            {
              "id": "builtin-cn-fast",
              "name": "国产高速复核",
              "builtin": true,
              "strategy": "verify",
              "defaultScope": "turn",
              "slots": [
                { "engine": "dsh" },
                { "engine": "kimi" }
              ]
            }
          ]
        }
        """
        let presets = try JSONDecoder().decode(CollaborationPresetsResponse.self, from: Data(presetsJSON.utf8))
        XCTAssertEqual(presets.presets.count, 2)
        XCTAssertEqual(presets.presets[0].strategy, .dualReview)
        XCTAssertEqual(presets.presets[1].slots.map(\.engine), ["dsh", "kimi"])

        // 6. Wire-format strict body assertions
        // 6a. Approval decision encodes `answers` as `Record<string, string[]>`
        let approvalData = try JSONEncoder().encode(
            URLSessionAPIClient.ApprovalDecisionRequestBody(
                decision: "allow",
                answers: ["value": "staging"]
            )
        )
        let approvalObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: approvalData) as? [String: Any])
        XCTAssertEqual(Set(approvalObj.keys), Set(["decision", "answers"]))
        let answersMap = try XCTUnwrap(approvalObj["answers"] as? [String: [String]])
        XCTAssertEqual(answersMap["value"], ["staging"])

        // 6b. Switch account encodes `accountId` + `pinToSession`
        let accountData = try JSONEncoder().encode(
            URLSessionAPIClient.SwitchAccountRequestBody(accountId: "dsh_env_prod", pinToSession: true)
        )
        let accountObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: accountData) as? [String: Any])
        XCTAssertEqual(accountObj["accountId"] as? String, "dsh_env_prod")
        XCTAssertEqual(accountObj["pinToSession"] as? Bool, true)

        // 6c. Delegation dispatch encodes `preset` (omits for `.auto`)
        let dispatchData = try JSONEncoder().encode(URLSessionAPIClient.DelegationDispatchBody(strategy: .dualReview))
        let dispatchObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: dispatchData) as? [String: Any])
        XCTAssertEqual(Set(dispatchObj.keys), Set(["preset"]))
        XCTAssertEqual(dispatchObj["preset"] as? String, "dual_review")

        let autoDispatchData = try JSONEncoder().encode(URLSessionAPIClient.DelegationDispatchBody(strategy: .auto))
        let autoDispatchObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: autoDispatchData) as? [String: Any])
        XCTAssertTrue(autoDispatchObj.isEmpty)

        // 6d. Collaboration patch with strategyScope & reviewers
        let presetPatchData = try JSONEncoder().encode(
            URLSessionAPIClient.CollaborationPatchBody(
                enabled: true,
                strategy: .dualReview,
                strategyScope: "session",
                reviewers: [CollaborationReviewerSpec(agentId: "local-dsh", focus: "security")]
            )
        )
        let presetPatchObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: presetPatchData) as? [String: Any])
        XCTAssertEqual(Set(presetPatchObj.keys), Set(["enabled", "strategy", "strategyScope", "reviewers"]))

        // 6e. Slash catalog lookup & fallback for dsh/omp/custom:* does not leak agy-only commands
        let multiSlash = try JSONDecoder().decode(
            SlashCatalogResponse.self,
            from: Data(#"{"engines":{"dsh":[{"name":"/review","description":"Code review"}]}}"#.utf8)
        )
        XCTAssertEqual(multiSlash.commands(forAgentId: "local-dsh", engine: "dsh").map(\.name), ["review"])
        let ompFallback = SlashCatalogResponse.fallbackCommands(forAgentId: "local-omp", engine: "omp")
        XCTAssertFalse(ompFallback.map(\.name).contains("grill-me"))
        XCTAssertTrue(ompFallback.map(\.name).contains("plan"))
    }

    // MARK: - Collaboration 3.0 Protocol Compatibility & Strict Wire Encoding (§3.2, §4.1, §5.2, §7.2)

    func testDecodesCollaborationV3HealthSessionDetailRoutesAndTolerantEnums() throws {
        // 1. Health capabilities.collaborationV3
        let healthV3 = try JSONDecoder().decode(
            HealthResponse.self,
            from: Data(#"{"ok":true,"protocolVersion":1,"capabilities":{"mobilePairing":true,"keepAwake":true,"pushRelay":true,"collaborationV2":true,"collaborationV3":true}}"#.utf8)
        )
        XCTAssertEqual(healthV3.capabilities?.collaborationV3, true)
        XCTAssertEqual(healthV3.capabilities?.supportsCollaborationV3, true)

        let healthLegacy = try JSONDecoder().decode(
            HealthResponse.self,
            from: Data(#"{"ok":true,"protocolVersion":1,"capabilities":{"mobilePairing":true,"keepAwake":true,"pushRelay":true}}"#.utf8)
        )
        XCTAssertNil(healthLegacy.capabilities?.collaborationV3)
        XCTAssertEqual(healthLegacy.capabilities?.supportsCollaborationV3, false)

        // 2. SessionFaultKind tolerant decoding & client_not_allowed truth (never credential expired)
        let faults = try JSONDecoder().decode(
            [SessionFaultKind].self,
            from: Data(#"["client_not_allowed","forbidden","model_unavailable","auth","future_fault_x"]"#.utf8)
        )
        XCTAssertEqual(faults, [.clientNotAllowed, .forbidden, .modelUnavailable, .auth, .other("future_fault_x")])
        XCTAssertFalse(SessionFaultKind.clientNotAllowed.isCredentialFailure)
        XCTAssertFalse(SessionFaultKind.forbidden.isCredentialFailure)
        XCTAssertTrue(SessionFaultKind.auth.isCredentialFailure)
        XCTAssertEqual(SessionFaultKind.clientNotAllowed.displayTitle(language: .zhHans), "403 · 渠道拒绝客户端")
        XCTAssertFalse(SessionFaultKind.clientNotAllowed.displayTitle(language: .zhHans).contains("认证"))
        XCTAssertFalse(SessionFaultKind.clientNotAllowed.displayTitle(language: .zhHans).contains("凭据"))

        // 3. Full V3 SessionCollaborationState inside nested Mac Core session
        let sessionJSON = """
        {
          "workItem": { "id": "wi_v3", "title": "V3 Collab", "projectId": "proj_1" },
          "stage": { "id": "st_v3", "workItemId": "wi_v3", "agentId": "local-claude", "attempts": 1, "status": "claimed" },
          "session": {
            "stageId": "st_v3",
            "attempt": 1,
            "state": "review",
            "canAccept": false,
            "fault": {
              "kind": "client_not_allowed",
              "summary": "上游中转站拒绝当前 CLI 客户端",
              "at": "2026-12-13T10:00:00Z",
              "recoverable": true,
              "recoveryMode": "restart"
            },
            "collaboration": {
              "deliveryGap": "仍有 1 项双引擎复核结论待处理，暂不可验收",
              "policy": {
                "version": 3,
                "revision": 4,
                "enabled": true,
                "processEnabled": true,
                "strategy": "dual_review",
                "strategyScope": "turn",
                "confirmation": "model",
                "confirmModels": ["claude-opus-4-6"],
                "relayLimit": 2,
                "maxRecoveries": 3,
                "allowedAgentIds": [],
                "excludedAgentIds": ["local-omp"],
                "maxDelegationsPerChain": 6,
                "maxParallelReadonly": 3,
                "maxDepth": 1,
                "longRunRemindMinutes": 30
              },
              "activeChainId": "ch_1",
              "activeChainUsed": 2,
              "activeChainLimit": 6,
              "activeChainSummary": {
                "chainId": "ch_1",
                "used": 2,
                "limit": 6,
                "startedCount": 3,
                "usage": {
                  "inputTokens": 12400,
                  "outputTokens": 3100,
                  "measuredAttempts": 2,
                  "unknownAttempts": 1
                }
              },
              "waitingForDelegations": true,
              "autoResumePaused": false,
              "blockedReason": "loop_detected",
              "blockedDetail": "连续两次相似失败，已暂停自动推进",
              "pendingApprovals": [
                {
                  "delegationId": "del_v3_1",
                  "childStageId": "st_child_1",
                  "childWorkItemId": "wi_child_1",
                  "childAttempt": 1,
                  "targetAgentId": "local-codex",
                  "targetEngine": "codex",
                  "title": "安全边界复核",
                  "approvalId": "start_del_v3_1",
                  "tool": "delegation_start",
                  "kind": "delegation_start",
                  "detail": "确认使用指定模型启动复核",
                  "createdAt": "2026-12-13T10:01:00Z"
                }
              ],
              "delegations": [
                {
                  "id": "del_v3_1",
                  "childWorkItemId": "wi_child_1",
                  "childStageId": "st_child_1",
                  "chainId": "ch_1",
                  "targetAgentId": "local-codex",
                  "targetEngine": "codex",
                  "targetModel": "gpt-5.3-codex",
                  "targetEffort": "high",
                  "mode": "readonly",
                  "title": "安全边界复核",
                  "instruction": "检查权限绕过风险",
                  "status": "stop_unconfirmed",
                  "startApprovalStatus": "pending",
                  "deliveredToParent": false,
                  "readonlyVerification": "clean",
                  "faultKind": "client_not_allowed",
                  "execution": {
                    "stageAttempt": 1,
                    "inputSeq": 2,
                    "requestedModel": "gpt-5.3-codex",
                    "requestedEffort": "high",
                    "reportedModel": "gpt-5.3-codex-mini",
                    "accountLabel": "工作账号",
                    "routeLabel": "官方直连",
                    "inputTokens": 4200,
                    "outputTokens": 900,
                    "durationMs": 14500
                  },
                  "task": {
                    "revision": 5,
                    "runNo": 2,
                    "attemptNo": 3,
                    "recoveries": 2,
                    "policyRevision": 4,
                    "owner": "user",
                    "origin": "review",
                    "intent": "交叉复核关键鉴权逻辑",
                    "expected": "列出所有安全隐患与验证方法",
                    "slot": "review-1",
                    "minProtection": 2,
                    "relayStopped": false,
                    "hold": "渠道 403 拒绝，请改派其他组合",
                    "startedCount": 3,
                    "lastAction": "自动接力切换渠道",
                    "lastFault": "client_not_allowed",
                    "locks": { "agentId": "local-codex" },
                    "route": {
                      "id": "r_codex_1",
                      "agentId": "local-codex",
                      "name": "Codex",
                      "engine": "codex",
                      "tier": 1,
                      "model": "gpt-5.3-codex",
                      "effort": "high",
                      "accountLabel": "工作账号",
                      "routeLabel": "官方直连",
                      "channel": "official"
                    },
                    "findings": [
                      { "decision": "adopted", "evidence": "auth.ts:42", "reason": "补齐校验", "verification": "swift test pass" }
                    ],
                    "supplements": [
                      { "id": "sup_1", "text": "重点看 token 刷新路径", "at": "2026-12-13T10:02:00Z" }
                    ]
                  },
                  "createdAt": "2026-12-13T10:00:00Z"
                }
              ]
            }
          }
        }
        """
        let session = try JSONDecoder().decode(CockpitSession.self, from: Data(sessionJSON.utf8))
        XCTAssertEqual(session.fault?.kind, .clientNotAllowed)
        let collab = try XCTUnwrap(session.collaboration)
        XCTAssertEqual(collab.deliveryGap, "仍有 1 项双引擎复核结论待处理，暂不可验收")
        XCTAssertTrue(collab.policy.isV3)
        XCTAssertEqual(collab.policy.revision, 4)
        XCTAssertEqual(collab.policy.processEnabled, true)
        XCTAssertEqual(collab.policy.confirmation, .model)
        XCTAssertEqual(collab.policy.relayLimit, 2)
        XCTAssertEqual(collab.policy.maxRecoveries, 3)
        XCTAssertEqual(collab.policy.allowedAgentIds, [])
        XCTAssertEqual(collab.blockedReason, "loop_detected")
        XCTAssertEqual(collab.activeChainSummary?.startedCount, 3)
        XCTAssertEqual(collab.activeChainSummary?.usage.unknownAttempts, 1)

        let pending = try XCTUnwrap(collab.pendingApprovals.first)
        XCTAssertEqual(pending.kind, "delegation_start")
        XCTAssertTrue(pending.isStartApproval)

        let del = try XCTUnwrap(collab.delegations.first)
        XCTAssertTrue(del.isV3)
        XCTAssertTrue(del.isActive)
        XCTAssertEqual(del.status, "stop_unconfirmed")
        XCTAssertEqual(del.faultKind, .clientNotAllowed)
        XCTAssertEqual(del.execution?.reportedModel, "gpt-5.3-codex-mini")
        XCTAssertEqual(del.execution?.inputTokens, 4200)
        XCTAssertEqual(del.execution?.durationMs, 14500)
        XCTAssertEqual(del.task?.revision, 5)
        XCTAssertEqual(del.task?.runNo, 2)
        XCTAssertEqual(del.task?.attemptNo, 3)
        XCTAssertEqual(del.task?.owner, "user")
        XCTAssertEqual(del.task?.findings?.count, 1)
        XCTAssertEqual(del.task?.isHandled, true)
        XCTAssertEqual(del.task?.supplements?.count, 1)

        // 4. DelegationDetailResponse (sibling workItem + stage + session + attempts + controls + chainSummary)
        let detailJSON = """
        {
          "delegation": {
            "id": "del_v3_1",
            "childStageId": "st_child_1",
            "targetAgentId": "local-codex",
            "targetEngine": "codex",
            "mode": "readonly",
            "title": "安全边界复核",
            "status": "completed",
            "deliveredToParent": false,
            "conclusion": "未发现越权漏洞。",
            "task": { "revision": 6, "runNo": 2, "attemptNo": 3, "recoveries": 1, "owner": "user", "origin": "review", "minProtection": 2, "startedCount": 2 }
          },
          "workItem": { "id": "wi_child_1", "title": "安全边界复核", "projectId": "proj_1" },
          "stage": { "id": "st_child_1", "workItemId": "wi_child_1", "agentId": "local-codex", "attempts": 3 },
          "session": {
            "stageId": "st_child_1",
            "attempt": 3,
            "state": "review",
            "rounds": [
              { "number": 1, "inputs": [{ "seq": 1, "text": "开始检查" }], "conclusion": "未发现越权漏洞。" }
            ]
          },
          "attempts": [
            { "id": "del_v3_1", "title": "安全边界复核", "status": "failed", "faultKind": "client_not_allowed", "task": { "revision": 2, "runNo": 1, "attemptNo": 1, "recoveries": 0, "owner": "agent", "origin": "review", "minProtection": 2, "startedCount": 1 } },
            { "id": "del_v3_1", "title": "安全边界复核", "status": "completed", "task": { "revision": 6, "runNo": 2, "attemptNo": 3, "recoveries": 1, "owner": "user", "origin": "review", "minProtection": 2, "startedCount": 2 } }
          ],
          "controls": [
            {
              "actor": "mobile:ios-1",
              "at": "2026-12-13T10:05:00Z",
              "command": { "requestId": "req_1", "revision": 5, "runNo": 2, "attemptNo": 3, "action": "takeover" }
            }
          ],
          "chainSummary": {
            "chainId": "ch_1",
            "used": 1,
            "limit": 6,
            "startedCount": 2,
            "usage": { "measuredAttempts": 0, "unknownAttempts": 2 }
          }
        }
        """
        let detail = try JSONDecoder().decode(DelegationDetailResponse.self, from: Data(detailJSON.utf8))
        XCTAssertEqual(detail.delegation.id, "del_v3_1")
        XCTAssertEqual(detail.childSession?.attempts, 3)
        XCTAssertEqual(detail.childSession?.turns.count, 1)
        XCTAssertEqual(detail.attempts.count, 2)
        XCTAssertEqual(detail.controls.first?.actor, "mobile:ios-1")
        XCTAssertEqual(detail.controls.first?.command.action, .takeover)
        XCTAssertEqual(detail.chainSummary?.usage.unknownAttempts, 2)

        // 5. Read-only CollaborationRoutesResponse
        let routesJSON = """
        {
          "routes": [
            {
              "id": "r_1",
              "agentId": "local-codex",
              "name": "Codex",
              "engine": "codex",
              "tier": 1,
              "model": "gpt-5.3-codex",
              "effort": "high",
              "accountId": "acc_1",
              "accountLabel": "主账号",
              "routeLabel": "官方直连",
              "channel": "official"
            },
            {
              "id": "r_2",
              "agentId": "local-omp",
              "name": "OMP",
              "engine": "omp",
              "tier": 3,
              "model": "default",
              "accountLabel": "本机默认",
              "routeLabel": "中转网关",
              "channel": "relay",
              "unavailable": "冷却中"
            }
          ]
        }
        """
        let routesResp = try JSONDecoder().decode(CollaborationRoutesResponse.self, from: Data(routesJSON.utf8))
        XCTAssertEqual(routesResp.routes.count, 2)
        XCTAssertTrue(routesResp.routes[0].isAvailable)
        XCTAssertFalse(routesResp.routes[1].isAvailable)
        XCTAssertEqual(routesResp.routes[0].tier, 1)
    }

    func testCollaborationV3StrictWireEncoding() throws {
        // 1. TaskCommand strict encoding (omits nil optional keys)
        let approveCmd = TaskCommand(requestId: "req-approve-1", revision: 3, runNo: 1, attemptNo: 2, action: .approve)
        let approveObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(approveCmd)) as? [String: Any])
        XCTAssertEqual(Set(approveObj.keys), Set(["requestId", "revision", "runNo", "attemptNo", "action"]))
        XCTAssertEqual(approveObj["action"] as? String, "approve")

        let reassignCmd = TaskCommand(requestId: "req-reassign-1", revision: 4, runNo: 1, attemptNo: 2, action: .reassign, routeId: "r_codex_2")
        let reassignObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(reassignCmd)) as? [String: Any])
        XCTAssertEqual(Set(reassignObj.keys), Set(["requestId", "revision", "runNo", "attemptNo", "action", "routeId"]))
        XCTAssertEqual(reassignObj["routeId"] as? String, "r_codex_2")

        let waiveCmd = TaskCommand(requestId: "req-waive-1", revision: 5, runNo: 1, attemptNo: 2, action: .waive, reason: "人工已验证通过")
        let waiveObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(waiveCmd)) as? [String: Any])
        XCTAssertEqual(Set(waiveObj.keys), Set(["requestId", "revision", "runNo", "attemptNo", "action", "reason"]))

        // 2. Versioned child stage input carries BOTH clientMessageId and delegation version vector
        let inputBody = URLSessionAPIClient.StageInputRequestBody(
            body: "请顺便核对超时配置",
            clientMessageId: "msg-uuid-123",
            delegation: StageInputDelegationVersion(revision: 5, runNo: 2, attemptNo: 3)
        )
        let inputObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(inputBody)) as? [String: Any])
        XCTAssertEqual(Set(inputObj.keys), Set(["body", "clientMessageId", "delegation"]))
        let delVer = try XCTUnwrap(inputObj["delegation"] as? [String: Int])
        XCTAssertEqual(delVer, ["revision": 5, "runNo": 2, "attemptNo": 3])

        // 3. V3 Collaboration PATCH carries version: 3 + revision + decoupled processEnabled & review settings
        let v3Patch = URLSessionAPIClient.CollaborationPatchBody(
            version: 3,
            revision: 7,
            processEnabled: false,
            enabled: true,
            strategy: .verify,
            strategyScope: "turn",
            confirmation: .next,
            relayLimit: -1,
            maxRecoveries: 3
        )
        let v3PatchObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(v3Patch)) as? [String: Any])
        XCTAssertEqual(v3PatchObj["version"] as? Int, 3)
        XCTAssertEqual(v3PatchObj["revision"] as? Int, 7)
        XCTAssertEqual(v3PatchObj["processEnabled"] as? Bool, false)
        XCTAssertEqual(v3PatchObj["enabled"] as? Bool, true)
        XCTAssertEqual(v3PatchObj["strategy"] as? String, "verify")
        XCTAssertEqual(v3PatchObj["strategyScope"] as? String, "turn")
        XCTAssertEqual(v3PatchObj["confirmation"] as? String, "next")
        XCTAssertEqual(v3PatchObj["relayLimit"] as? Int, -1)
        XCTAssertEqual(v3PatchObj["maxRecoveries"] as? Int, 3)
        XCTAssertNil(v3PatchObj["reviewers"])
    }

    func testCreateWorkItemRequestWireContractAndWorkItemDetail201Decoding() throws {
        // 1. Wire JSON MUST send `title` + `goal` (NEVER `body`), and omit empty / "default" optional fields.
        let reqWithDefaults = CreateWorkItemRequest(
            projectId: "proj-armil",
            workspaceMode: .local,
            developAgentId: "local-codex",
            model: "",
            effort: "default",
            serviceTier: "default",
            permissionMode: .auto,
            goalMode: nil,
            body: "  \n排查新建会话报错\n顺便检查 201 响应解码  "
        )
        let defaultObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(reqWithDefaults)) as? [String: Any])
        XCTAssertEqual(defaultObj["template"] as? String, "session")
        XCTAssertEqual(defaultObj["projectId"] as? String, "proj-armil")
        XCTAssertEqual(defaultObj["title"] as? String, "排查新建会话报错")
        XCTAssertEqual(defaultObj["goal"] as? String, "排查新建会话报错\n顺便检查 201 响应解码")
        XCTAssertNil(defaultObj["body"], "POST /api/v1/work-items must send title+goal, NOT body")
        XCTAssertNil(defaultObj["model"], "Empty model must be omitted to satisfy Core NewWorkItemSchema min(1)")
        XCTAssertNil(defaultObj["effort"], "Default effort should be omitted")
        XCTAssertNil(defaultObj["serviceTier"], "Default serviceTier should be omitted")
        XCTAssertEqual(defaultObj["agents"] as? [String: String], ["develop": "local-codex"])
        XCTAssertEqual(defaultObj["workspaceMode"] as? String, "local")
        XCTAssertEqual(defaultObj["permissionMode"] as? String, "auto")

        // 2. Explicit model / effort / serviceTier / long single-line title truncation (<= 80 chars)
        let longLine = String(repeating: "A", count: 120)
        let reqExplicit = CreateWorkItemRequest(
            projectId: "proj-armil",
            workspaceMode: .worktree,
            developAgentId: "local-claude",
            model: "claude-sonnet-4-5",
            effort: "high",
            serviceTier: "fast",
            permissionMode: .auto,
            goalMode: GoalModeCreatePayload(enabled: true, objective: "Complete fix"),
            body: longLine
        )
        let explicitObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(reqExplicit)) as? [String: Any])
        XCTAssertEqual((explicitObj["title"] as? String)?.count, 80)
        XCTAssertEqual(explicitObj["goal"] as? String, longLine)
        XCTAssertEqual(explicitObj["model"] as? String, "claude-sonnet-4-5")
        XCTAssertEqual(explicitObj["effort"] as? String, "high")
        XCTAssertEqual(explicitObj["serviceTier"] as? String, "fast")

        // 3. Decoding real Core 201 `WorkItemDetail` response MUST preserve stageId, requestedAgents, attempts, and running status
        let real201JSON = """
        {
          "id": "31eff8e5-22a9-4945-b116-2a138f6f77c7",
          "projectId": "proj-armil",
          "template": "session",
          "inputRevision": 1,
          "controlVersion": 1,
          "title": "帮我检查一下新建会话报错",
          "goal": "帮我检查一下新建会话报错",
          "status": "pending",
          "requestedAgents": { "develop": "local-codex" },
          "permissionMode": "auto",
          "model": "gpt-5.4",
          "effort": "medium",
          "workspaceMode": "local",
          "stages": [
            {
              "id": "abd97a51-1daa-413d-82e6-8983530463ea",
              "workItemId": "31eff8e5-22a9-4945-b116-2a138f6f77c7",
              "seq": 0,
              "stageKey": "session",
              "capability": "develop",
              "status": "ready",
              "attempts": 0,
              "createdAt": "2026-12-18T14:02:40.361Z",
              "updatedAt": "2026-12-18T14:02:40.361Z"
            }
          ],
          "createdAt": "2026-12-18T14:02:40.361Z",
          "updatedAt": "2026-12-18T14:02:40.361Z"
        }
        """
        let decoded = try JSONDecoder().decode(CockpitSession.self, from: Data(real201JSON.utf8))
        XCTAssertEqual(decoded.workItemId, "31eff8e5-22a9-4945-b116-2a138f6f77c7")
        XCTAssertEqual(decoded.stageId, "abd97a51-1daa-413d-82e6-8983530463ea")
        XCTAssertEqual(decoded.agentId, "local-codex")
        XCTAssertEqual(decoded.attempts, 0)
        XCTAssertEqual(decoded.status, .running)
        XCTAssertEqual(decoded.model, "gpt-5.4")
        XCTAssertEqual(decoded.effort, "medium")
        XCTAssertEqual(decoded.title, "帮我检查一下新建会话报错")
    }
}
