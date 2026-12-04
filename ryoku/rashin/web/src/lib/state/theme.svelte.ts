// /api/theme resolves the active shell appearance, or the Ryoku fallback.
// All tokens live on the document so portalled controls see the same theme.

import { api } from "$lib/api/client";

const ROLE_VARS = {
  background: "--backdrop",
  onBackground: "--on-backdrop",
  surface: "--paper",
  surfaceContainerLow: "--paper-lift",
  surfaceContainer: "--panel",
  surfaceContainerHigh: "--control",
  onSurface: "--ink",
  onSurfaceVariant: "--ink-dim",
  outline: "--theme-outline",
  outlineVariant: "--theme-outline-variant",
  inverseSurface: "--bone",
  inverseOnSurface: "--ink-on-bone",
  primary: "--sun",
  onPrimary: "--on-sun",
  secondary: "--secondary",
  onSecondary: "--on-secondary",
  tertiary: "--tertiary",
  onTertiary: "--on-tertiary",
  error: "--alert",
  onError: "--on-alert",
} as const;

interface Appearance {
  preset: string;
  fontUi: string;
  fontDisplay: string;
  fontMono: string;
  radiusControl: number;
  radiusPanel: number;
  spacing: number;
  motionMs: number;
  scale: number;
}

export interface Wallpaper {
  available: boolean;
  kind: "image" | "video" | string;
  rev: string;
}

interface ThemeAnswer {
  roles?: Record<string, string>;
  appearance?: Appearance | null;
  material?: { glass?: boolean } | null;
  reduceMotion?: boolean;
  wallpaper?: Partial<Wallpaper>;
}

const HEX = /^#[0-9a-f]{6}([0-9a-f]{2})?$/i;

function isLight(hex: string | undefined): boolean {
  if (!hex || !HEX.test(hex)) return false;
  const rgb = parseInt(hex.slice(1, 7), 16);
  return 0.299 * (rgb >> 16) + 0.587 * ((rgb >> 8) & 255) + 0.114 * (rgb & 255) > 127.5;
}

function setToken(style: CSSStyleDeclaration, token: string, value: string | undefined): void {
  if (value === undefined) style.removeProperty(token);
  else style.setProperty(token, value);
}

function applyTheme(root: HTMLElement, roles: ThemeAnswer["roles"], appearance: ThemeAnswer["appearance"]): void {
  const { style } = root;
  for (const [role, cssVar] of Object.entries(ROLE_VARS)) {
    const v = roles?.[role];
    setToken(style, cssVar, typeof v === "string" && HEX.test(v) ? v : undefined);
  }
  style.colorScheme = isLight(roles?.background ?? roles?.surface) ? "light" : "dark";

  for (const [name, value] of [
    ["--theme-font-ui", appearance?.fontUi],
    ["--theme-font-display", appearance?.fontDisplay],
    ["--theme-font-mono", appearance?.fontMono],
  ] as const) {
    const family = value?.trim();
    setToken(style, name, family ? `"${CSS.escape(family)}"` : undefined);
  }
  for (const [name, value, min, max, unit] of [
    ["--radius", appearance?.radiusControl, 0, 128, "px"],
    ["--island-radius", appearance?.radiusPanel, 0, 128, "px"],
    ["--density", appearance?.spacing, 0.5, 2, ""],
    ["--scale", appearance?.scale, 0.5, 2, ""],
    ["--t-mid", appearance?.motionMs, 0, 2000, "ms"],
  ] as const) {
    setToken(style, name, typeof value === "number" && Number.isFinite(value)
      ? `${Math.min(max, Math.max(min, value))}${unit}`
      : undefined);
  }
  if (appearance?.preset) root.dataset.stylePreset = appearance.preset;
  else delete root.dataset.stylePreset;
  root.classList.toggle("style-x", !!appearance);
}

class ThemeStore {
  light = $state(false);
  reduceMotion = $state(false);
  glass = $state(false);
  wallpaper = $state<Wallpaper | null>(null);
  private lastTheme = "";
  private timer: number | null = null;
  private request: AbortController | null = null;

  private refreshVisible = (): void => {
    if (!document.hidden) void this.refresh();
  };

  private async refresh(): Promise<void> {
    if (this.request) return;
    const request = new AbortController();
    this.request = request;
    try {
      const t = (await api.theme(request.signal)) as ThemeAnswer;
      if (request.signal.aborted) return;
      const root = document.documentElement;
      const signature = JSON.stringify([t.roles, t.appearance]);
      if (signature !== this.lastTheme) {
        applyTheme(root, t.roles, t.appearance);
        this.light = isLight(t.roles?.surface);
        this.lastTheme = signature;
      }
      this.reduceMotion = t.reduceMotion === true;
      this.glass = t.material?.glass === true;
      root.classList.toggle("reduce-motion", this.reduceMotion);
      const w = t.wallpaper;
      const next: Wallpaper | null = w?.available ? { available: true, kind: w.kind ?? "image", rev: w.rev ?? "" } : null;
      if (next?.kind !== this.wallpaper?.kind || next?.rev !== this.wallpaper?.rev) this.wallpaper = next;
    } catch {
      // Keep the last applied appearance while the local daemon reconnects.
    } finally {
      if (this.request === request) this.request = null;
    }
  }

  start(): void {
    if (this.timer !== null) return;
    this.refreshVisible();
    this.timer = window.setInterval(this.refreshVisible, 2000);
    document.addEventListener("visibilitychange", this.refreshVisible);
    window.addEventListener("focus", this.refreshVisible);
  }

  stop(): void {
    if (this.timer !== null) window.clearInterval(this.timer);
    this.timer = null;
    this.request?.abort();
    this.request = null;
    document.removeEventListener("visibilitychange", this.refreshVisible);
    window.removeEventListener("focus", this.refreshVisible);
  }
}

export const theme = new ThemeStore();
