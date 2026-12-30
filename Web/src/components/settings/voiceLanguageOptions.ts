// Rune Weaver Dashboard — Language dropdown options and language-linked voice filtering.

import type { VoiceDescriptor } from "../../api";

export interface LanguageOption {
  value: string;
  label: string;
}

export interface FilteredVoicesResult {
  voices: VoiceDescriptor[];
  usedPrimaryFallback: boolean;
  primaryLanguageCode: string | null;
}

const CURATED_LANGUAGES = [
  "en",
  "en-US",
  "en-GB",
  "en-AU",
  "es",
  "es-ES",
  "es-MX",
  "fr",
  "fr-FR",
  "de",
  "de-DE",
  "it",
  "it-IT",
  "pt",
  "pt-BR",
  "ja",
  "ja-JP",
  "ko",
  "ko-KR",
  "zh",
  "zh-CN",
  "zh-TW",
  "nl",
  "pl",
  "ru",
  "sv",
  "hi",
  "ar",
] as const;

/** Normalizes underscore separators and casing for BCP-47 locale tags. */
export function normalizeLocaleTag(tag: string): string {
  const cleaned = tag.trim().replace(/_/g, "-");
  if (!cleaned) return "";
  if (cleaned.toLowerCase() === "auto") return "auto";
  const parts = cleaned.split("-").filter(Boolean);
  if (parts.length === 0) return "";
  return parts
    .map((part, idx) => {
      if (idx === 0) return part.toLowerCase();
      if (part.length === 2) return part.toUpperCase();
      if (part.length === 4) {
        return part[0].toUpperCase() + part.slice(1).toLowerCase();
      }
      return part;
    })
    .join("-");
}

/** Extracts the lowercase primary language subtag (e.g. "en" from "en-US"). */
export function primaryLanguageSubtag(tag: string): string {
  const normalized = normalizeLocaleTag(tag);
  if (!normalized || normalized === "auto") return "";
  return normalized.split("-")[0].toLowerCase();
}

function createDisplayNames(type: "language" | "region"): Intl.DisplayNames | null {
  try {
    if (typeof Intl !== "undefined" && typeof Intl.DisplayNames === "function") {
      return new Intl.DisplayNames(["en"], { type });
    }
  } catch {
    // Fall back to raw locale codes when Intl.DisplayNames is unavailable.
  }
  return null;
}

const languageDisplayNames = createDisplayNames("language");
const regionDisplayNames = createDisplayNames("region");

/** Formats a BCP-47 locale tag as a human-readable option label. */
export function formatLanguageLabel(tag: string): string {
  const normalized = normalizeLocaleTag(tag);
  if (!normalized || normalized === "auto") {
    return "Auto-detect (All languages)";
  }
  const parts = normalized.split("-");
  const langCode = parts[0];
  let langName: string | undefined;
  try {
    langName = languageDisplayNames?.of(langCode);
  } catch {
    langName = undefined;
  }
  if (!langName || langName.toLowerCase() === langCode.toLowerCase()) {
    return normalized;
  }

  const regionPart = parts.find((part, idx) => idx > 0 && part.length === 2);
  if (regionPart) {
    let regionName: string | undefined;
    try {
      regionName = regionDisplayNames?.of(regionPart);
    } catch {
      regionName = undefined;
    }
    if (regionName && regionName.toUpperCase() !== regionPart.toUpperCase()) {
      return `${langName} — ${regionName} (${normalized})`;
    }
  }
  return `${langName} (${normalized})`;
}

/** Builds sorted, deduplicated Language dropdown options from curated + discovered voice locales. */
export function buildLanguageOptions(
  availableVoices: readonly VoiceDescriptor[],
  currentLanguage: string,
): LanguageOption[] {
  const byKey = new Map<string, LanguageOption>();

  const add = (rawTag: string) => {
    const normalized = normalizeLocaleTag(rawTag);
    if (!normalized || normalized === "auto") return;
    const key = normalized.toLowerCase();
    if (byKey.has(key)) return;
    byKey.set(key, {
      value: normalized,
      label: formatLanguageLabel(normalized),
    });
  };

  for (const tag of CURATED_LANGUAGES) add(tag);
  for (const voice of availableVoices) {
    if (voice.language) add(voice.language);
  }

  const trimmedCurrent = currentLanguage.trim();
  const normalizedCurrent = normalizeLocaleTag(trimmedCurrent);
  if (normalizedCurrent && normalizedCurrent !== "auto") {
    const key = normalizedCurrent.toLowerCase();
    if (!byKey.has(key)) {
      byKey.set(key, {
        value: trimmedCurrent,
        label: formatLanguageLabel(trimmedCurrent),
      });
    }
  }

  const sorted = Array.from(byKey.values()).sort((a, b) =>
    a.label.localeCompare(b.label, "en", { sensitivity: "base" }),
  );
  return [{ value: "auto", label: "Auto-detect (All languages)" }, ...sorted];
}

/** Filters voices by selected TTS provider and language, falling back to primary subtag when needed. */
export function filterVoicesByProviderAndLanguage(
  availableVoices: readonly VoiceDescriptor[],
  ttsProvider: string,
  language: string,
): FilteredVoicesResult {
  const byProvider =
    ttsProvider === "kokoro"
      ? availableVoices.filter((v) => v.provider === "kokoro")
      : ttsProvider === "system"
        ? availableVoices.filter((v) => v.provider === "system")
        : [...availableVoices];

  const normalizedLang = normalizeLocaleTag(language);
  if (!normalizedLang || normalizedLang === "auto") {
    return {
      voices: byProvider,
      usedPrimaryFallback: false,
      primaryLanguageCode: null,
    };
  }

  const primary = primaryLanguageSubtag(normalizedLang);
  const isRegional = normalizedLang.includes("-");

  if (!isRegional) {
    return {
      voices: byProvider.filter((v) => primaryLanguageSubtag(v.language) === primary),
      usedPrimaryFallback: false,
      primaryLanguageCode: primary,
    };
  }

  const exact = byProvider.filter(
    (v) => normalizeLocaleTag(v.language).toLowerCase() === normalizedLang.toLowerCase(),
  );
  if (exact.length > 0) {
    return {
      voices: exact,
      usedPrimaryFallback: false,
      primaryLanguageCode: primary,
    };
  }

  const primaryMatches = byProvider.filter(
    (v) => primaryLanguageSubtag(v.language) === primary,
  );
  return {
    voices: primaryMatches,
    usedPrimaryFallback: primaryMatches.length > 0,
    primaryLanguageCode: primary,
  };
}
