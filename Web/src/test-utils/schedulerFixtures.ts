// Rune Weaver Dashboard — Shared scheduler fixtures for SchedulerManager component tests.

export function job(overrides: Record<string, unknown> = {}) {
  return {
    id: "33333333-3333-3333-3333-333333333333",
    name: "morning digest",
    schedule: "0 8 * * *",
    prompt: "Summarize mail",
    enabled: true,
    pollAccount: null,
    pollQuery: null,
    pollMailbox: null,
    pollIntervalSeconds: null,
    runAt: null,
    firedAt: null,
    expiresAt: null,
    createdBy: "owner",
    createdAt: new Date(0).toISOString(),
    updatedAt: new Date(0).toISOString(),
    ...overrides,
  };
}

// The Schedules surface reads booked sends on mount beside the jobs list, so
// the jobs-focused mocks answer that read here instead of letting it fall
// through to a write recorder or an unrelated payload.
export const EMPTY_SENDS_RESPONSE = { sends: [], count: 0 };
