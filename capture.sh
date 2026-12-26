#!/usr/bin/env bash
set -euo pipefail

: "${CAPTURE_URL:?Set CAPTURE_URL to the exact preview URL}"
: "${CAPTURE_DIR:?Set CAPTURE_DIR for screenshots}"
export CAPTURE_URL CAPTURE_DIR

run() {
  /usr/bin/time -p "$@"
}

run mkdir -p "$CAPTURE_DIR"
run node --input-type=module - <<'NODE'
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

const runtime = join(process.env.HOME, '.local/share/omgithub-playwright');
const require = createRequire(join(runtime, 'package.json'));
const { chromium } = require('playwright');
const config = JSON.parse(readFileSync(join(runtime, process.platform === 'darwin' ? 'metal.json' : 'linux.json'), 'utf8'));
if (process.platform === 'linux') {
  try { process.env.DISPLAY ||= ':' + readFileSync(join(runtime, 'display'), 'utf8').trim(); }
  catch (error) { console.error(`Browser display unavailable: ${error.message}`); process.exit(75); }
}

const url = process.env.CAPTURE_URL;
const output = process.env.CAPTURE_DIR;
let browser;
let exitCode = 0;
try {
  browser = await chromium.launch({ ...config.browser.launchOptions, timeout: 30000 });
  const views = [
    { name: 'desktop', viewport: { width: 1440, height: 900 } },
    { name: 'mobile', viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true },
  ];
  for (const view of views) {
    const context = await browser.newContext(view);
    const page = await context.newPage();
    page.setDefaultTimeout(30000);
    const pageErrors = [];
    page.on('pageerror', error => pageErrors.push(error.message));
    let response;
    try {
      response = await page.goto(url, { waitUntil: 'load', timeout: 45000 });
    } catch (error) {
      console.error(`Temporary navigation failure (${view.name}): ${error.message}`);
      exitCode = 75;
      await context.close();
      break;
    }
    if (!response?.ok()) {
      const status = response?.status();
      console.error(`Preview navigation failed (${view.name}): HTTP ${status ?? 'no response'}`);
      exitCode = !status || [408, 429, 500, 502, 503, 504].includes(status) ? 75 : 1;
      await context.close();
      break;
    }
    try {
      await page.locator('#game canvas').waitFor({ state: 'visible', timeout: 30000 });
      await page.waitForFunction(() => document.fonts.status === 'loaded', { timeout: 10000 });
      await page.waitForTimeout(1200);
      if (pageErrors.length) throw new Error(`Page runtime error: ${pageErrors.join('; ')}`);
      await page.screenshot({ path: join(output, `final-${view.name}.png`), fullPage: false, timeout: 30000 });
      console.log(`Captured ${view.name}: ${join(output, `final-${view.name}.png`)}`);
    } catch (error) {
      if (!page.isClosed() && !pageErrors.length && (error.name === 'TimeoutError' || !browser.isConnected())) {
        console.error(`Temporary browser/render wait failure (${view.name}): ${error.message}`);
        exitCode = 75;
      } else {
        console.error(`Rendering defect (${view.name}): ${error.message}`);
        exitCode = 1;
      }
      await context.close();
      break;
    }
    await context.close();
  }
} catch (error) {
  console.error(`Temporary browser infrastructure failure: ${error.message}`);
  exitCode = 75;
} finally {
  if (browser) {
    try { await browser.close(); }
    catch (error) { console.error(`Browser close failed: ${error.message}`); exitCode ||= 75; }
  }
}
process.exitCode = exitCode;
NODE
