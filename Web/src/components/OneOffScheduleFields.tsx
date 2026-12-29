// Rune Weaver Dashboard — One-off check-in date/time and recurring end-date inputs.

import type { SchedulerMisfirePolicy } from "../api";
import InfoTip from "./InfoTip";

interface OneOffScheduleFieldsProps {
  mode: "oneoff" | "expires";
  value: string;
  onChange: (value: string) => void;
  misfirePolicy?: SchedulerMisfirePolicy;
  onMisfirePolicyChange?: (policy: SchedulerMisfirePolicy) => void;
}

export default function OneOffScheduleFields({
  mode,
  value,
  onChange,
  misfirePolicy = "catch_up",
  onMisfirePolicyChange,
}: OneOffScheduleFieldsProps) {
  if (mode === "expires") {
    return (
      <div className="form-label mt-4">
        <span>
          End Date (Optional){" "}
          <InfoTip
            text="Automatically disables this recurring schedule after the selected date and time."
            label="End date guidance"
          />
        </span>
        <div className="oneoff-input-row">
          <input
            type="datetime-local"
            aria-label="End Date"
            value={value}
            onChange={(e) => onChange(e.target.value)}
          />
          {value ? (
            <button
              type="button"
              className="ghost"
              onClick={() => onChange("")}
            >
              Clear
            </button>
          ) : null}
        </div>
      </div>
    );
  }

  return (
    <div className="wizard-step">
      <h4>Choose Check-In Date &amp; Time</h4>
      <div className="form-label">
        <span>
          Run Once At{" "}
          <InfoTip
            text="Local date and time when the agent will wake up, execute your instructions, and automatically disable this check-in."
            label="One-off time guidance"
          />
        </span>
        <input
          type="datetime-local"
          aria-label="Run Once At"
          value={value}
          onChange={(e) => onChange(e.target.value)}
          required
        />
        <span className="muted text-xs">
          Must be at least 60 seconds and at most 730 days in the future.
        </span>
      </div>

      {onMisfirePolicyChange ? (
        <div className="checkbox-row mt-4">
          <input
            type="checkbox"
            id="wizard-oneoff-catch-up"
            checked={misfirePolicy === "catch_up"}
            onChange={(e) =>
              onMisfirePolicyChange(e.target.checked ? "catch_up" : "strict")
            }
          />
          <label htmlFor="wizard-oneoff-catch-up">
            <span>If Mac is asleep, fire on wake (recommended)</span>
          </label>
          <InfoTip
            text="Catch-up ensures a reminder is never dropped if your Mac was asleep or offline at the exact minute. Uncheck to skip reminders missed by more than 5 minutes."
            label="One-off misfire policy guidance"
          />
        </div>
      ) : null}
    </div>
  );
}
