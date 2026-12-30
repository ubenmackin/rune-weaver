// Rune Weaver Dashboard — Unit tests for voice language options and linked voice filtering.

import { describe, expect, it } from "vitest";
import type { VoiceDescriptor } from "../../api";
import {
  buildLanguageOptions,
  filterVoicesByProviderAndLanguage,
  formatLanguageLabel,
  normalizeLocaleTag,
} from "./voiceLanguageOptions";

const SAMPLE_VOICES: VoiceDescriptor[] = [
  { id: "af_heart", name: "Heart (US Female)", language: "en-US", provider: "kokoro", quality: "neural" },
  { id: "bf_emma", name: "Emma (UK Female)", language: "en-GB", provider: "kokoro", quality: "neural" },
  { id: "Samantha", name: "Samantha (en-US)", language: "en-US", provider: "system", quality: "enhanced" },
  { id: "Daniel", name: "Daniel (en-GB)", language: "en-GB", provider: "system", quality: "enhanced" },
  { id: "Monica", name: "Monica (es-ES)", language: "es-ES", provider: "system", quality: "standard" },
  { id: "Amelie", name: "Amelie (fr-CA)", language: "fr-CA", provider: "system", quality: "standard" },
];

describe("voiceLanguageOptions", () => {
  it("normalizes locale tags and formats readable labels", () => {
    expect(normalizeLocaleTag("en_us")).toBe("en-US");
    expect(normalizeLocaleTag("AUTO")).toBe("auto");
    expect(formatLanguageLabel("auto")).toBe("Auto-detect (All languages)");
    expect(formatLanguageLabel("en-US")).toContain("en-US");
    expect(formatLanguageLabel("en-US")).toContain("English");
  });

  it("includes auto first, discovered locales, and preserves custom saved tags", () => {
    const options = buildLanguageOptions(SAMPLE_VOICES, "tlh-KL");
    expect(options[0]).toEqual({ value: "auto", label: "Auto-detect (All languages)" });
    expect(options.some((o) => o.value === "fr-CA")).toBe(true);
    expect(options.some((o) => o.value === "tlh-KL")).toBe(true);
    // Deduplicated case-insensitively
    const enUSMatches = options.filter((o) => o.value.toLowerCase() === "en-us");
    expect(enUSMatches).toHaveLength(1);
  });

  it("filters voices by provider and language with regional fallback", () => {
    // Auto shows all voices for provider
    expect(
      filterVoicesByProviderAndLanguage(SAMPLE_VOICES, "kokoro", "auto").voices.map((v) => v.id),
    ).toEqual(["af_heart", "bf_emma"]);

    // Base language matches all regional variants
    expect(
      filterVoicesByProviderAndLanguage(SAMPLE_VOICES, "auto", "en").voices.map((v) => v.id),
    ).toEqual(["af_heart", "bf_emma", "Samantha", "Daniel"]);

    // Exact regional match
    const exact = filterVoicesByProviderAndLanguage(SAMPLE_VOICES, "kokoro", "en-US");
    expect(exact.usedPrimaryFallback).toBe(false);
    expect(exact.voices.map((v) => v.id)).toEqual(["af_heart"]);

    // Regional fallback when provider has primary-language voices but no exact regional match
    const fallback = filterVoicesByProviderAndLanguage(SAMPLE_VOICES, "kokoro", "en-AU");
    expect(fallback.usedPrimaryFallback).toBe(true);
    expect(fallback.primaryLanguageCode).toBe("en");
    expect(fallback.voices.map((v) => v.id)).toEqual(["af_heart", "bf_emma"]);

    // No match returns empty array without fallback
    const empty = filterVoicesByProviderAndLanguage(SAMPLE_VOICES, "kokoro", "es-ES");
    expect(empty.usedPrimaryFallback).toBe(false);
    expect(empty.voices).toEqual([]);
  });
});
