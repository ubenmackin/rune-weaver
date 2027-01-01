// Rune Weaver Dashboard — Unified header-as-disclosure section for SessionSidebar.

import type { ReactNode } from "react";
import { ChevronDownIcon, ChevronRightIcon } from "../icons";

interface SidebarDisclosureSectionProps {
  title: string;
  count?: number;
  isOpen: boolean;
  onToggle: () => void;
  icon?: ReactNode;
  actions?: ReactNode;
  className?: string;
  headerClassName?: string;
  testId?: string;
  children: ReactNode;
}

export default function SidebarDisclosureSection({
  title,
  count,
  isOpen,
  onToggle,
  icon,
  actions,
  className = "",
  headerClassName = "",
  testId,
  children,
}: SidebarDisclosureSectionProps) {
  return (
    <div
      className={`sidebar-disclosure-section ${className}`.trim()}
      data-testid={testId}
    >
      <div className={`sidebar-disclosure-header ${headerClassName}`.trim()}>
        <button
          type="button"
          className="sidebar-disclosure-toggle"
          aria-expanded={isOpen}
          onClick={onToggle}
        >
          {isOpen ? (
            <ChevronDownIcon size={12} />
          ) : (
            <ChevronRightIcon size={12} />
          )}
          {icon ? <span className="sidebar-disclosure-icon">{icon}</span> : null}
          <span className="sidebar-disclosure-title">{title}</span>
          {typeof count === "number" ? (
            <span className="sidebar-disclosure-count">({count})</span>
          ) : null}
        </button>
        {actions ? (
          <div className="sidebar-disclosure-actions">{actions}</div>
        ) : null}
      </div>
      {isOpen ? <div className="sidebar-disclosure-body">{children}</div> : null}
    </div>
  );
}
