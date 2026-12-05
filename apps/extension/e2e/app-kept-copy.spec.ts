import { cpSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { chromium } from "@playwright/test";
import { EXTENSION_ID } from "../src/config.ts";
import { expect, extensionPath, profileWithFakeHelper, test } from "./fixtures.ts";

// A copy loaded from the Mac app's folder. Browsers never update an extension loaded from a folder,
// so the extension restarts itself when the folder holds another version. Only a real browser shows
// that it reads its own files fresh from disk, and that restarting loads the folder again.

test("restarts into the version the Mac app put in its folder", async () => {
  const folder = mkdtempSync(join(tmpdir(), "app-e2e-copy-"));
  cpSync(extensionPath, folder, { recursive: true });
  // the app's mark on its folder
  writeFileSync(join(folder, "install.json"), JSON.stringify({ updates: "app" }));
  // a browser before the setup: nothing to lose by restarting
  const dir = profileWithFakeHelper("none", false, "", undefined, false);
  const context = await chromium.launchPersistentContext(join(dir, "profile"), {
    channel: "chromium",
    args: [`--disable-extensions-except=${folder}`, `--load-extension=${folder}`],
  });
  try {
    if (context.serviceWorkers().length === 0) await context.waitForEvent("serviceworker");
    // Developer mode, as in a browser where someone loaded the folder; without it the browser turns
    // an unpacked extension off when it restarts
    const extensions = await context.newPage();
    await extensions.goto("chrome://extensions");
    await extensions.evaluate(() => {
      type Private = { developerPrivate: { updateProfileConfiguration(update: object): Promise<void> } };
      return (globalThis as unknown as { chrome: Private }).chrome.developerPrivate.updateProfileConfiguration({
        inDeveloperMode: true,
      });
    });
    await extensions.close();

    const popup = await context.newPage();
    await popup.goto(`chrome-extension://${EXTENSION_ID}/popup.html`);
    await expect(popup.getByRole("heading", { name: "Welcome to Passwords Plus" })).toBeVisible();

    // the app swaps the folder for the next version
    const manifest = JSON.parse(readFileSync(join(folder, "manifest.json"), "utf8"));
    writeFileSync(join(folder, "manifest.json"), JSON.stringify({ ...manifest, version: "99.0.0" }));

    // the popup asks how things are, which is when the extension looks; restarting closes the popup
    await popup.waitForEvent("close");
    await expect
      .poll(async () => {
        const page = await context.newPage();
        try {
          await page.goto(`chrome-extension://${EXTENSION_ID}/popup.html`);
          type Runtime = { runtime: { getManifest(): { version: string } } };
          return await page.evaluate(
            () => (globalThis as unknown as { chrome: Runtime }).chrome.runtime.getManifest().version,
          );
        } catch {
          // still restarting
          return undefined;
        } finally {
          await page.close();
        }
      })
      .toBe("99.0.0");
  } finally {
    await context.close();
    rmSync(dir, { recursive: true, force: true });
    rmSync(folder, { recursive: true, force: true });
  }
});
