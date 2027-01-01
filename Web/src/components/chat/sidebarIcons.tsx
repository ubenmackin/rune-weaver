// Rune Weaver Dashboard — Lightweight sidebar-local SVG icons for heartbeats and webhooks.
// Kept outside icons.tsx to respect the legacy line budget in fileBudgets.test.ts.

import type { SVGProps } from "react";

interface SidebarIconProps extends SVGProps<SVGSVGElement> {
  size?: number;
  title?: string;
}

export function HeartbeatIcon({
  size = 14,
  className = "",
  title,
  ...props
}: SidebarIconProps) {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="2"
      strokeLinecap="round"
      strokeLinejoin="round"
      className={className}
      aria-hidden={title ? undefined : true}
      {...props}
    >
      {title ? <title>{title}</title> : null}
      <polyline points="22 12 18 12 15 20 9 4 6 12 2 12" />
    </svg>
  );
}

export function WebhookIcon({
  size = 14,
  className = "",
  title,
  ...props
}: SidebarIconProps) {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="2"
      strokeLinecap="round"
      strokeLinejoin="round"
      className={className}
      aria-hidden={title ? undefined : true}
      {...props}
    >
      {title ? <title>{title}</title> : null}
      <polygon points="13 2 3 14 12 14 11 22 21 10 12 10 13 2" />
    </svg>
  );
}
