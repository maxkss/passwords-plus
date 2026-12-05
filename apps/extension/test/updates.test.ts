import { describe, expect, it } from "vitest";
import { AppKeptCopy, isNewer, OVERDUE_MS, PendingUpdate } from "../src/updates.ts";

function setup(busy: boolean) {
  const state = { busy, restarts: 0, now: 0 };
  const update = new PendingUpdate({
    busy: () => state.busy,
    restart: () => state.restarts++,
    now: () => state.now,
  });
  return { state, update };
}

describe("PendingUpdate", () => {
  it("installs right away when nothing would be lost", () => {
    const { state, update } = setup(false);
    update.available("2.0.0");
    expect(state.restarts).toBe(1);
  });

  it("waits while unlocked, then installs once the session ends", () => {
    const { state, update } = setup(true);
    update.available("2.0.0");
    expect(state.restarts).toBe(0);
    expect(update.version).toBe("2.0.0");
    expect(update.applyIfHarmless()).toBe(false);
    state.busy = false;
    expect(update.applyIfHarmless()).toBe(true);
    expect(state.restarts).toBe(1);
  });

  it("installs when the user asks, even while unlocked", () => {
    const { state, update } = setup(true);
    update.available("2.0.0");
    update.apply();
    expect(state.restarts).toBe(1);
  });

  it("does nothing without a waiting version", () => {
    const { state, update } = setup(false);
    expect(update.applyIfHarmless()).toBe(false);
    update.apply();
    expect(state.restarts).toBe(0);
  });

  it("forgets a version that turned out not to be there", () => {
    const { state, update } = setup(true);
    update.available("2.0.0");
    update.withdraw();
    expect(update.version).toBeUndefined();
    state.busy = false;
    expect(update.applyIfHarmless()).toBe(false);
  });

  it("is overdue after a day of waiting, counted from the first version seen", () => {
    const { state, update } = setup(true);
    update.available("2.0.0");
    state.now = OVERDUE_MS - 1;
    update.available("2.0.1");
    expect(update.overdue).toBe(false);
    state.now = OVERDUE_MS;
    expect(update.overdue).toBe(true);
    expect(update.version).toBe("2.0.1");
  });
});

describe("isNewer", () => {
  it.each([
    ["1.10.0", "1.9.2", true],
    ["2.0", "1.9.9", true],
    ["1.0.1", "1.0", true],
    ["1.0.0", "1.0", false],
    ["1.2.0", "1.2.1", false],
  ])("%s newer than %s: %s", (a, b, expected) => {
    expect(isNewer(a, b)).toBe(expected);
  });
});

/** The extension's folder, and the Mac app beside it. */
function copy(folder: { updates: string; version: string }, app: { held?: string; arrives?: boolean } = {}) {
  const state = { installs: 0, reloads: 0 };
  const kept = new AppKeptCopy({
    running: "1.3.0",
    read: async (file) => (file === "/install.json" ? { updates: folder.updates } : { version: folder.version }),
    held: async () => app.held,
    install: async () => {
      state.installs++;
      if (app.held && app.arrives !== false) folder.version = app.held;
    },
    reload: () => state.reloads++,
  });
  return { state, kept };
}

describe("AppKeptCopy", () => {
  it.each([
    ["nothing new anywhere", { updates: "app", version: "1.3.0" }, { held: "1.3.0" }, undefined],
    ["a newer version waiting in the app", { updates: "app", version: "1.3.0" }, { held: "1.4.0" }, "1.4.0"],
    ["a version another browser had installed", { updates: "app", version: "1.4.0" }, {}, "1.4.0"],
    ["an app that holds an older version", { updates: "app", version: "1.3.0" }, { held: "1.2.0" }, undefined],
    ["a version that isn't one", { updates: "app", version: "1.3.0" }, { held: "<b>2</b>" }, undefined],
    // loaded from a build folder or a download: the app's folder isn't ours, so its versions aren't
    ["a copy the app doesn't keep", { updates: "none", version: "1.3.0" }, { held: "1.4.0" }, undefined],
  ])("%s", async (_, folder, app, expected) => {
    expect(await copy(folder, app).kept.newer()).toBe(expected);
  });

  it("has the app install the waiting version, then restarts into it", async () => {
    const { state, kept } = copy({ updates: "app", version: "1.3.0" }, { held: "1.4.0" });
    expect(await kept.install()).toBe(true);
    // asked again before the restart happens: still one restart
    expect(await kept.install()).toBe(true);
    expect(state).toEqual({ installs: 1, reloads: 1 });
  });

  it("doesn't restart, or offer the version again, when it never reaches the folder", async () => {
    const { state, kept } = copy({ updates: "app", version: "1.3.0" }, { held: "1.4.0", arrives: false });
    expect(await kept.install()).toBe(false);
    expect(state.reloads).toBe(0);
    expect(await kept.newer()).toBeUndefined();
  });

  it("isn't kept when install.json can't be read (a build from before it)", async () => {
    const kept = new AppKeptCopy({
      running: "1.3.0",
      read: async () => {
        throw new TypeError("Failed to fetch");
      },
      held: async () => "1.4.0",
      install: async () => {},
      reload: () => {},
    });
    expect(await kept.kept()).toBe(false);
    expect(await kept.newer()).toBeUndefined();
  });
});
