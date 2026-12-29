import { FitAddon } from './vendor/addon-fit.mjs';
import { Unicode11Addon } from './vendor/addon-unicode11.mjs';
import { Terminal } from './vendor/xterm.mjs';

const UNSAVED_MARK = '● ';
const PASTE_CONTROLS = /[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f]/g;

let nvimRunning = false;

const terminal = new Terminal({
  allowProposedApi: true,
  fontFamily: 'Osaka-Mono, "Hack Nerd Font Mono", monospace',
  fontSize: 15,
  scrollback: 0,
});
const fit = new FitAddon();
terminal.loadAddon(fit);
terminal.loadAddon(new Unicode11Addon());
terminal.unicode.activeVersion = '11';
terminal.open(document.getElementById('screen'));
fit.fit();
terminal.focus();
// xterm.js does not strip an end-of-paste sequence from the pasted text, so the rest would run as keys
document.getElementById('screen').addEventListener(
  'paste',
  (event) => {
    event.preventDefault();
    event.stopImmediatePropagation();
    terminal.paste(event.clipboardData.getData('text/plain').replace(PASTE_CONTROLS, ''));
  },
  { capture: true },
);

function stop(message) {
  nvimRunning = false;
  terminal.reset();
  terminal.write(`${message.replaceAll('\n', '\r\n')}\r\n\r\nEnter で開き直します`);
  terminal.onData((data) => {
    if (data === '\r') location.reload();
  });
}

async function closeTab() {
  const { id } = await chrome.tabs.getCurrent();
  await chrome.tabs.remove(id);
}

function onExit({ code, message }) {
  nvimRunning = false;
  if (code === 0) return closeTab();
  stop(message ?? `nvim が終了しました (${code})`);
}

function receive(message) {
  switch (message.type) {
    case 'output':
      terminal.write(Uint8Array.fromBase64(message.data));
      return;
    case 'exit':
      onExit(message);
      return;
    default:
      console.warn('unknown message', message.type);
  }
}

async function start() {
  const { host, profile, error } = await chrome.runtime.sendMessage({ type: 'connect' });
  if (error) throw new Error(error);
  const port = chrome.runtime.connectNative(host);
  port.onMessage.addListener((message) => {
    receive(message);
    if (message.type === 'exit') port.disconnect();
  });
  port.onDisconnect.addListener(() => {
    const reason = chrome.runtime.lastError?.message ?? '';
    stop(`nvim につながりません: ${reason}\n端末の nvim で :ChromeBookmarks を実行し、登録を確認してください`);
  });
  port.postMessage({ type: 'terminal', profile, cols: terminal.cols, rows: terminal.rows });
  nvimRunning = true;
  const send = (message) => {
    if (nvimRunning) port.postMessage(message);
  };
  terminal.onData((data) => send({ type: 'input', data }));
  terminal.onResize(({ cols, rows }) => send({ type: 'resize', cols, rows }));
}

terminal.onTitleChange((title) => {
  document.title = title;
});
new ResizeObserver(() => fit.fit()).observe(document.getElementById('screen'));
addEventListener('beforeunload', (event) => {
  if (nvimRunning && document.title.startsWith(UNSAVED_MARK)) event.preventDefault();
});

start().catch((error) => stop(`nvim を開けません: ${error.message}`));
