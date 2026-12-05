// A new version of the extension that the browser has downloaded. The browser installs it once the
// extension is idle, and ours never is: it keeps Apple's helper connected so the session lasts. So
// we restart the extension ourselves, but only when that costs the user nothing (no unlocked session
// to lose), or when they ask for it, or after a day of waiting, when they've stepped away.

/** How long an update may wait for a harmless moment before the user's next break will do. */
export const OVERDUE_MS = 24 * 60 * 60_000;

export interface UpdateDeps {
  /** Whether restarting now would end something: an unlocked session, or a code on screen. */
  busy: () => boolean;
  /** Restarts the extension, which installs the waiting version. */
  restart: () => void;
  now?: () => number;
}

export class PendingUpdate {
  #version: string | undefined;
  #since = 0;

  constructor(private readonly deps: UpdateDeps) {}

  /** The waiting version, if any. */
  get version(): string | undefined {
    return this.#version;
  }

  /** Waiting long enough that the user's next break (screen lock, time away) is the moment. */
  get overdue(): boolean {
    return this.#version !== undefined && this.#now() - this.#since >= OVERDUE_MS;
  }

  /** The browser downloaded `version`: installs it now if that's harmless. */
  available(version: string): void {
    if (this.#version === undefined) this.#since = this.#now();
    this.#version = version;
    this.applyIfHarmless();
  }

  /** Installs the waiting version if nothing would be lost; call whenever the session changes. */
  applyIfHarmless(): boolean {
    if (this.#version === undefined || this.deps.busy()) return false;
    this.deps.restart();
    return true;
  }

  /** The user asked for it. */
  apply(): void {
    if (this.#version !== undefined) this.deps.restart();
  }

  /** The waiting version turned out not to be there: nothing waits any more. */
  withdraw(): void {
    this.#version = undefined;
  }

  #now(): number {
    return (this.deps.now ?? Date.now)();
  }
}

// A copy the Mac app keeps up to date. This fork isn't in the browser stores, and a browser never
// updates an extension loaded from a folder. So the app downloads each release, and the user loads
// the extension once from the app's folder (apps/companion, ExtensionUpdates). The app marks that
// folder in install.json. A new version waits in the app until we ask for it, since swapping the
// files under a running extension would mix two versions; then we restart, which loads the folder
// again. Another browser using the same folder finds the new version on disk instead.

/** Whether dotted version `a` is newer than `b`: 1.10.0 is newer than 1.9.2. */
export function isNewer(a: string, b: string): boolean {
  const x = a.split(".").map(Number);
  const y = b.split(".").map(Number);
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    if ((x[i] ?? 0) !== (y[i] ?? 0)) return (x[i] ?? 0) > (y[i] ?? 0);
  }
  return false;
}

const VERSION = /^\d{1,6}(\.\d{1,6}){0,3}$/;

function version(value: unknown): string | undefined {
  return typeof value === "string" && VERSION.test(value) ? value : undefined;
}

export interface AppKeptCopyDeps {
  /** The version that's running. */
  running: string;
  /** Reads one of the extension's own files as it is on disk now. */
  read: (file: "/install.json" | "/manifest.json") => Promise<unknown>;
  /** The newest version the Mac app holds, if it keeps the extension. */
  held: () => Promise<string | undefined>;
  /** Has the Mac app put its newest version in the folder. */
  install: () => Promise<unknown>;
  /** Restarts the extension, which loads the folder again. */
  reload: () => void;
}

export class AppKeptCopy {
  #kept: Promise<boolean> | undefined;
  #installing: Promise<boolean> | undefined;
  /** A version the app offered that didn't reach our folder, so it isn't offered again. */
  #missed: string | undefined;

  constructor(private readonly deps: AppKeptCopyDeps) {}

  /** Whether the Mac app keeps this copy up to date. A copy loaded from anywhere else isn't. */
  kept(): Promise<boolean> {
    this.#kept ??= this.deps.read("/install.json").then(
      (install) => (install as { updates?: unknown } | null)?.updates === "app",
      () => false,
    );
    return this.#kept;
  }

  /** A version to move to: in the folder already, or waiting in the app. */
  async newer(): Promise<string | undefined> {
    if (!(await this.kept())) return undefined;
    const onDisk = await this.#onDisk();
    if (onDisk !== undefined && onDisk !== this.deps.running) return onDisk;
    const held = version(await this.deps.held().catch(() => undefined));
    return held !== undefined && held !== this.#missed && isNewer(held, this.deps.running) ? held : undefined;
  }

  /**
   * Moves to the newer version: has the app put it in the folder, then restarts. Without a new
   * version in the folder afterwards there's nothing to restart for, and the answer is false.
   */
  install(): Promise<boolean> {
    // One restart only: the extension lives on for a moment after asking for it, and a browser
    // turns off an extension that asks over and over.
    this.#installing ??= this.#install().then((restarting) => {
      if (!restarting) this.#installing = undefined;
      return restarting;
    });
    return this.#installing;
  }

  async #install(): Promise<boolean> {
    const held = await this.deps.held().catch(() => undefined);
    await this.deps.install().catch(() => {});
    const onDisk = await this.#onDisk();
    if (onDisk !== undefined && onDisk !== this.deps.running) {
      this.deps.reload();
      return true;
    }
    this.#missed = held;
    return false;
  }

  async #onDisk(): Promise<string | undefined> {
    const manifest = await this.deps.read("/manifest.json").catch(() => undefined);
    return version((manifest as { version?: unknown } | undefined)?.version);
  }
}
