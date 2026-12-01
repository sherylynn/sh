#!/usr/bin/env node
// Verify a real WorkBuddy page and Chromium's actual GPU device, not just glxinfo.
'use strict';

const port = Number(process.argv[2]);
if (!Number.isInteger(port) || port < 1 || port > 65535) {
  throw new Error('usage: workbuddy-electron-gpu-check.cjs <CDP port>');
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

async function connectWebSocket(url) {
  const ws = new WebSocket(url);
  await new Promise((resolve, reject) => {
    const timeout = setTimeout(() => reject(new Error('WebSocket timeout')), 5000);
    ws.addEventListener('open', () => { clearTimeout(timeout); resolve(); }, { once: true });
    ws.addEventListener('error', (event) => { clearTimeout(timeout); reject(event.error || new Error('WebSocket failed')); }, { once: true });
  });
  return ws;
}

async function cdp(ws, method, params = {}) {
  const id = Math.floor(Math.random() * 1000000000) + 1;
  return await new Promise((resolve, reject) => {
    const timeout = setTimeout(() => { ws.removeEventListener('message', listener); reject(new Error(`CDP ${method} timeout`)); }, 8000);
    const listener = (event) => {
      const response = JSON.parse(event.data);
      if (response.id !== id) return;
      clearTimeout(timeout);
      ws.removeEventListener('message', listener);
      if (response.error) reject(new Error(`CDP ${method}: ${response.error.message}`));
      else resolve(response.result);
    };
    ws.addEventListener('message', listener);
    ws.send(JSON.stringify({ id, method, params }));
  });
}

async function waitForEndpoint(path, retries = 25) {
  for (let attempt = 0; attempt < retries; attempt++) {
    try {
      const response = await fetch(`http://127.0.0.1:${port}${path}`, { signal: AbortSignal.timeout(1000) });
      if (response.ok) return await response.json();
    } catch (_) { /* WorkBuddy is still starting. */ }
    await sleep(800);
  }
  throw new Error(`DevTools endpoint unavailable: ${path}`);
}

async function main() {
  const version = await waitForEndpoint('/json/version');
  // Avoid treating a healthy GPU process displaying an Electron error page as a passed migration.
  let pageHealthy = false;
  let pageDetails = null;
  for (let attempt = 0; attempt < 25 && !pageHealthy; attempt++) {
    const targets = await waitForEndpoint('/json/list', 10);
    const page = targets.find((target) => target.type === 'page' && /WorkBuddy/i.test(target.title || ''));
    if (page) {
      const pageWs = await connectWebSocket(page.webSocketDebuggerUrl);
      try {
        const result = await cdp(pageWs, 'Runtime.evaluate', {
          expression: '({title:document.title,ready:document.readyState,elements:document.querySelectorAll("*").length,bodyTextLength:document.body?.innerText?.length||0})',
          returnByValue: true,
        });
        pageDetails = result.result?.value || null;
        pageHealthy = pageDetails?.ready === 'complete' && pageDetails?.elements >= 100 && pageDetails?.bodyTextLength >= 20;
      } finally {
        pageWs.close();
      }
    }
    if (!pageHealthy) await sleep(800);
  }
  // Only sample Chromium's GPU after the real app renderer has initialized.
  const ws = await connectWebSocket(version.webSocketDebuggerUrl);
  let gpu;
  try {
    gpu = (await cdp(ws, 'SystemInfo.getInfo')).gpu;
  } finally {
    ws.close();
  }
  const attributes = gpu?.auxAttributes || {};
  const features = gpu?.featureStatus || {};
  const device = gpu?.devices?.[0] || {};
  const evidence = {
    chromium: version.Browser,
    gpuDevice: device.deviceString,
    gpuCompositing: features.gpu_compositing,
    rasterization: features.rasterization,
    webgl: features.webgl,
    glImplementationParts: attributes.glImplementationParts,
    processCrashCount: attributes.processCrashCount,
    page: pageDetails,
  };
  console.log(JSON.stringify(evidence, null, 2));
  if (!/Adreno \(TM\) 830/.test(device.deviceString || '') ||
      features.gpu_compositing !== 'enabled' ||
      features.rasterization !== 'enabled' ||
      attributes.glImplementationParts !== '(gl=egl-angle,angle=opengl)' ||
      attributes.processCrashCount !== 0 ||
      !pageHealthy) {
    throw new Error('WorkBuddy Electron GPU or real UI did not pass verification');
  }
}

main().then(() => {
  // Chromium CDP WebSockets/fetch may keep Node.js 22's event loop alive after
  // successful verification; the result is complete and all sockets are closed.
  process.exit(0);
}).catch((error) => {
  console.error(error.message);
  process.exit(1);
});
