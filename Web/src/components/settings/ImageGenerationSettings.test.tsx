// Rune Weaver Dashboard — Image generation provider settings coverage.
// Covers the tri-state toggle, restart helper, save payload, and invalid-value
// error for supportsImageGeneration plus the optional image model field.

import { render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import type { ProviderConfigData } from "../../api";
import { jsonResponse } from "../../test-utils/http";
import SettingsManager from "../SettingsManager";
import { ProvidersTab } from "./ProvidersTab";
import type { ProviderEntry } from "./settingsTypes";

const createMockFetch = (settings: Record<string, unknown>, onPut?: (payload: Record<string, unknown>) => void) =>
  vi.fn(async (_input: string | URL | Request, init?: RequestInit) => {
    if (init?.method === "PUT") {
      const payload = JSON.parse(init.body as string) as Record<string, unknown>;
      onPut?.(payload);
      return jsonResponse({ ...settings, ...payload });
    }
    return jsonResponse(settings);
  });

const mockSettings = {
  engineName: "Test Engine",
  logLevel: "info",
  defaultProvider: "mlx",
  fallbackProvider: "",
  providers: {
    mlx: {
      enabled: true,
      model: "gemma-4-9b",
      serverURL: "http://localhost:8080",
      apiStyle: "openai",
      contextLength: 32000,
    },
  },
  memoryVectorDBPath: "memory/vectors",
  memoryEpisodesDBPath: "memory/episodes.db",
  memoryEmbeddingModel: "bge-small-en-v1.5",
  memoryEmbeddingBackend: "local",
  voiceSTTProvider: "whisper",
  voiceWhisperModel: "base.en",
  voiceTTSProvider: "system",
  emailAccounts: [],
  pluginsDir: "~/.runeweaver/plugins",
  pluginsMarketplaceIndexURL:
    "https://raw.githubusercontent.com/ubenmackin/rune-weaver-marketplace/main/index.json",
  pluginsAutoRescan: true,
  configPath: "/Users/test/.runeweaver/config.toml",
};

function entry(config: Partial<ProviderConfigData> = {}): ProviderEntry {
  return {
    id: "p-0-mlx",
    name: "mlx",
    config: {
      enabled: true,
      model: "gemma-4-9b",
      ...config,
    },
  };
}

function renderProvidersTab(options: {
  providersList?: ProviderEntry[];
  handleProviderFieldChange?: (
    id: string,
    field: keyof ProviderConfigData,
    value: unknown,
  ) => void;
  onOpenStoreSecretModal?: (keyEnv: string, title: string, isStored: boolean) => void;
}) {
  return render(
    <ProvidersTab
      defaultProvider={options.providersList?.[0]?.name ?? "mlx"}
      setDefaultProvider={vi.fn()}
      fallbackProvider=""
      setFallbackProvider={vi.fn()}
      providerNames={(options.providersList ?? []).map((item) => item.name)}
      providersList={options.providersList ?? [entry()]}
      handleAddProvider={vi.fn()}
      handleProviderNameChange={vi.fn()}
      handleProviderFieldChange={options.handleProviderFieldChange ?? vi.fn()}
      handleRemoveProvider={vi.fn()}
      secretStatus={{}}
      onOpenStoreSecretModal={options.onOpenStoreSecretModal ?? vi.fn()}
      setError={vi.fn()}
      validationError={null}
    />,
  );
}

describe("ImageGenerationSettings", () => {
  beforeEach(() => {
    vi.unstubAllGlobals();
  });

  it("renders the three image generation options and restart helper", async () => {
    renderProvidersTab({});

    const select = screen.getByLabelText(
      "Supports Image Generation",
    ) as HTMLSelectElement;
    const options = Array.from(select.options).map((option) => option.value);
    expect(options).toEqual(["", "true", "false"]);
    const imageGenOptions = within(select);
    expect(imageGenOptions.getByRole("option", { name: "Unset" })).toBeDefined();
    expect(
      imageGenOptions.getByRole("option", { name: "Enabled (can generate images)" }),
    ).toBeDefined();
    expect(imageGenOptions.getByRole("option", { name: "Disabled" })).toBeDefined();
    expect(
      screen.getByText("Applies at boot; restart Rune Weaver after changing."),
    ).toBeDefined();
  });

  it("saves supportsImageGeneration and imageModel in the PUT payload", async () => {
    const user = userEvent.setup();
    const onPut = vi.fn();
    vi.stubGlobal("fetch", createMockFetch(mockSettings, onPut));

    render(<SettingsManager />);

    await waitFor(() => {
      expect(screen.getByDisplayValue("gemma-4-9b")).toBeDefined();
    });

    await user.selectOptions(
      screen.getByLabelText("Supports Image Generation"),
      "true",
    );
    await user.type(
      screen.getByLabelText("Image Model (Optional)"),
      "gpt-image-1",
    );
    await user.click(screen.getByRole("button", { name: "Save" }));

    await waitFor(() => {
      expect(screen.getByText("Settings saved.")).toBeDefined();
    });

    expect(onPut).toHaveBeenCalledTimes(1);
    const payload = onPut.mock.calls[0][0] as Record<string, unknown>;
    const providers = payload["providers"] as Record<string, Record<string, unknown>>;
    expect(providers["mlx"]).toMatchObject({
      supportsImageGeneration: true,
      imageModel: "gpt-image-1",
    });
  });

  it("surfaces the exact invalid supportsImageGeneration error and blocks save", async () => {
    const user = userEvent.setup();
    const onPut = vi.fn();
    // A native select cannot hold a non-option value, so the invalid value
    // arrives with the loaded settings and fails the save-time validation.
    const invalidSettings = {
      ...mockSettings,
      providers: {
        mlx: { ...mockSettings.providers.mlx, supportsImageGeneration: "x" },
      },
    };
    vi.stubGlobal("fetch", createMockFetch(invalidSettings, onPut));

    render(<SettingsManager />);

    await waitFor(() => {
      expect(screen.getByDisplayValue("gemma-4-9b")).toBeDefined();
    });

    const expectedError = `Invalid supportsImageGeneration for provider "mlx": supportsImageGeneration must be true, false, or empty (unset).`;
    // Editing an unrelated field marks the form dirty so Save enables,
    // while the loaded invalid value stays untouched for validation.
    await user.type(
      screen.getByLabelText("Image Model (Optional)"),
      "gpt-image-1",
    );
    await user.click(screen.getByRole("button", { name: "Save" }));

    await waitFor(() => {
      expect(
        screen.getAllByText(
          (_, element) => element?.textContent?.trim() === expectedError,
        ).length,
      ).toBeGreaterThan(0);
    });

    await waitFor(() => {
      expect(onPut).not.toHaveBeenCalled();
    });
  });
});
