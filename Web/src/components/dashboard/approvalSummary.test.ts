// Rune Weaver Dashboard — Unit tests for concise approval summary formatting.

import { describe, expect, it } from "vitest";
import type { PermissionRequest } from "../../api";
import { formatApprovalSummary } from "./approvalSummary";

function makeRequest(overrides: Partial<PermissionRequest>): PermissionRequest {
  return {
    id: "req-1",
    toolName: "api.request",
    description:
      "Performs one constrained HTTP API request (GET, POST, PUT, PATCH, DELETE) for smoke checks. Use for API health checks instead of curl.",
    input: { toolName: "api.request", argumentsJSON: "{}", callID: "call-1" },
    suggestedDurations: ["thisTime"],
    ...overrides,
  };
}

describe("formatApprovalSummary", () => {
  it("formats api.request with method and URL instead of docstring", () => {
    const summary = formatApprovalSummary(
      makeRequest({
        toolName: "api.request",
        intent: "Check current stock and price for INNOCN 49",
        input: {
          toolName: "api.request",
          callID: "call-2",
          argumentsJSON: JSON.stringify({
            method: "get",
            url: "https://api.example.com/v1/prices?sku=49C1G",
          }),
        },
      }),
    );
    expect(summary.headline).toBe("GET https://api.example.com/v1/prices?sku=49C1G");
    expect(summary.detail).toBe("Check current stock and price for INNOCN 49");
    expect(summary.isMonospaceHeadline).toBe(true);
  });

  it("formats calendar.create concisely", () => {
    const summary = formatApprovalSummary(
      makeRequest({
        toolName: "calendar.create",
        input: {
          toolName: "calendar.create",
          callID: "call-3",
          argumentsJSON: JSON.stringify({
            title: "Dr. Patel — Follow-up",
            calendarName: "Personal",
            start: "2027-01-07T14:00:00Z",
            notes: "Requested via email",
          }),
        },
      }),
    );
    expect(summary.headline).toBe('Add "Dr. Patel — Follow-up" to Personal');
    expect(summary.detail).toContain("Requested via email");
  });

  it("formats email.move same-folder markAsRead cleanly", () => {
    const summary = formatApprovalSummary(
      makeRequest({
        toolName: "email.move",
        input: {
          toolName: "email.move",
          callID: "call-4",
          argumentsJSON: JSON.stringify({
            account: "volcrypt",
            id: "123",
            mailbox: "INBOX",
            destination: "INBOX",
            markAsRead: true,
          }),
        },
      }),
    );
    expect(summary.headline).toBe("Mark email as read (INBOX)");
    expect(summary.detail).toBe("Account: volcrypt");
  });

  it("falls back to first sentence of description when args are malformed", () => {
    const summary = formatApprovalSummary(
      makeRequest({
        toolName: "custom.tool",
        description: "Runs a custom check on your data. Second very long manual paragraph goes here.",
        input: { toolName: "custom.tool", callID: "call-5", argumentsJSON: "{bad-json" },
      }),
    );
    expect(summary.headline).toBe("Runs a custom check on your data.");
    expect(summary.detail).toBeNull();
  });
});
