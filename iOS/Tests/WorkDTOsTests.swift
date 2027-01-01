// Rune Weaver iOS — Tests for Work Hub DTO decoding and WS live-sync events.

import Foundation
@testable import RuneWeaveriOS
import Testing

struct WorkDTOsTests {
    private let decoder = FlexibleDateDecoder.makeJSONDecoder()

    @Test
    func `Decodes SpaceDetailDTO with items, sessions, goals, and jobs`() throws {
        let spaceID = UUID()
        let itemID = UUID()
        let sessionID = UUID()
        let goalID = UUID()
        let jobID = UUID()

        let json = """
        {
          "space": {
            "id": "\(spaceID.uuidString)",
            "name": "Disney Trip",
            "summary": "June family vacation",
            "brief": "Lightning lane booking window opens 7 days prior.",
            "status": "active",
            "colorToken": "green",
            "sessionCount": 1,
            "goalCount": 1,
            "jobCount": 1,
            "monitorCount": 0
          },
          "items": [
            {
              "id": "\(itemID.uuidString)",
              "spaceId": "\(spaceID.uuidString)",
              "kind": "link",
              "title": "Park Hours",
              "body": "https://disneyworld.disney.go.com"
            }
          ],
          "sessions": [
            {
              "id": "\(sessionID.uuidString)",
              "title": "Booking Plan",
              "messageCount": 4,
              "createdAt": "2027-01-01T10:00:00Z",
              "updatedAt": "2027-01-01T11:00:00Z",
              "spaceId": "\(spaceID.uuidString)"
            }
          ],
          "goals": [
            {
              "id": "\(goalID.uuidString)",
              "title": "Finalize dining",
              "statement": "Book character breakfast",
              "status": "active",
              "progress": { "done": 1, "total": 3 },
              "stepIntervalMinutes": 1440,
              "spaceId": "\(spaceID.uuidString)"
            }
          ],
          "jobs": [
            {
              "id": "\(jobID.uuidString)",
              "name": "Lightning Lane Check-in",
              "schedule": "",
              "runAt": "2027-06-02T07:00:00Z",
              "enabled": true,
              "createdBy": "agent",
              "isMonitor": false
            }
          ]
        }
        """

        let detail = try decoder.decode(SpaceDetailDTO.self, from: Data(json.utf8))
        #expect(detail.space.id == spaceID)
        #expect(detail.space.brief.contains("Lightning lane"))
        #expect(detail.items.first?.isLink == true)
        #expect(detail.sessions.first?.id == sessionID)
        #expect(detail.goals.first?.progress.done == 1)
        #expect(detail.jobs.first?.id == jobID)
    }

    @Test
    func `Decodes SchedulerJobDTO with capital spaceID, epoch dates, and monitorState`() throws {
        let jobID = UUID()
        let spaceID = UUID()
        let json = """
        {
          "id": "\(jobID.uuidString)",
          "name": "Flight Price Monitor",
          "schedule": "0 */4 * * *",
          "prompt": "Check fares",
          "enabled": true,
          "spaceID": "\(spaceID.uuidString)",
          "isMonitor": true,
          "createdBy": "owner",
          "runAt": 1800000000,
          "monitorState": {
            "lastCheckedAt": 1798700000,
            "lastSummary": "No price change",
            "consecutiveUnchanged": 3,
            "consecutiveErrors": 0
          }
        }
        """

        let job = try decoder.decode(SchedulerJobDTO.self, from: Data(json.utf8))
        #expect(job.id == jobID)
        #expect(job.spaceID == spaceID)
        #expect(job.isMonitor)
        #expect(job.isOneOff)
        #expect(job.runAt == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(job.monitorState?.consecutiveUnchanged == 3)
        #expect(job.monitorState?.lastSummary == "No price change")
    }

    @Test
    func `Decodes GoalDetailDTO and SkillDocumentDTO`() throws {
        let goalID = UUID()
        let stepID = UUID()
        let triggerID = UUID()
        let goalJSON = """
        {
          "goal": {
            "id": "\(goalID.uuidString)",
            "title": "Ship iOS Slice 3",
            "statement": "Build flat Work Hub",
            "status": "needs_input",
            "progress": { "done": 2, "total": 4 },
            "stepIntervalMinutes": 60,
            "isPlanning": false
          },
          "steps": [
            {
              "id": "\(stepID.uuidString)",
              "goalId": "\(goalID.uuidString)",
              "ordinal": 0,
              "title": "Add DTOs",
              "status": "done"
            }
          ],
          "triggers": [
            {
              "id": "\(triggerID.uuidString)",
              "goalId": "\(goalID.uuidString)",
              "eventKind": "email.received",
              "pattern": "flight",
              "cooldownMinutes": 30
            }
          ],
          "events": [
            {
              "id": 42,
              "goalId": "\(goalID.uuidString)",
              "kind": "step_completed",
              "message": "Completed step 1"
            }
          ]
        }
        """
        let goalDetail = try decoder.decode(GoalDetailDTO.self, from: Data(goalJSON.utf8))
        #expect(goalDetail.goal.id == goalID)
        #expect(goalDetail.steps.first?.id == stepID)
        #expect(goalDetail.triggers.first?.cooldownMinutes == 30)
        #expect(goalDetail.events.first?.id == 42)

        let skillJSON = """
        {
          "slug": "flight-check",
          "name": "Flight Check",
          "description": "Search flight deals",
          "enabled": true,
          "source": "owner",
          "updatedAt": "2027-01-01T10:00:00Z",
          "body": "# Flight Check\\n1. Compare fares."
        }
        """
        let skill = try decoder.decode(SkillDocumentDTO.self, from: Data(skillJSON.utf8))
        #expect(skill.slug == "flight-check")
        #expect(skill.body.contains("# Flight Check"))
    }

    @Test
    func `WSIncomingEvent parses goal_updated and skills_changed`() {
        #expect(WSIncomingEvent.parse(frameText: #"{"type":"goal_updated"}"#) == .goalsChanged)
        #expect(WSIncomingEvent.parse(frameText: #"{"type":"skills_changed","slug":"flight-check"}"#) == .skillsChanged)
    }
}
