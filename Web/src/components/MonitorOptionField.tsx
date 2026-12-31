// Rune Weaver Dashboard — Stateful Monitor option field for recurring/watcher schedules.

import InfoTip from "./InfoTip";

interface MonitorOptionFieldProps {
  checked: boolean;
  onChange: (checked: boolean) => void;
}

export default function MonitorOptionField({
  checked,
  onChange,
}: MonitorOptionFieldProps) {
  return (
    <div className="checkbox-row mt-4" data-testid="monitor-option-field">
      <input
        type="checkbox"
        id="wizard-stateful-monitor"
        checked={checked}
        onChange={(e) => onChange(e.target.checked)}
      />
      <label htmlFor="wizard-stateful-monitor">
        <span>Stateful Monitor (quiet when unchanged)</span>
      </label>
      <InfoTip
        text="Remembers the prior state across runs. Unchanged checks auto-archive silently with no notification; meaningful changes surface immediately as milestones."
        label="Stateful monitor guidance"
      />
    </div>
  );
}
