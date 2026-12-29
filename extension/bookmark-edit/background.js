import { InvalidError, plan } from './plan.js';

const HOST = 'dot.bookmark_edit';
const ALARM = 'reconnect';

class RequestError extends Error {
  constructor(code, message) {
    super(message);
    this.code = code;
  }
}

let connection;
let queue = Promise.resolve();

const hex = (bytes) => Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');

async function profileName() {
  const { email } = await chrome.identity.getProfileUserInfo({ accountStatus: 'ANY' });
  if (email) return email;
  const { localProfile } = await chrome.storage.local.get('localProfile');
  if (localProfile) return localProfile;
  const created = `local-${hex(crypto.getRandomValues(new Uint8Array(4)))}`;
  await chrome.storage.local.set({ localProfile: created });
  return created;
}

async function openPort() {
  const profile = await profileName();
  const port = chrome.runtime.connectNative(HOST);
  port.onDisconnect.addListener(() => {
    console.warn(`${HOST} disconnected`, chrome.runtime.lastError?.message);
    connection = undefined;
  });
  port.onMessage.addListener((request) => receive(port, request));
  port.postMessage({ type: 'hello', profile });
  return profile;
}

/** 接続中の host に名乗った profile の名前を返す */
function connect() {
  connection ??= openPort().catch((error) => {
    connection = undefined;
    throw error;
  });
  return connection;
}

function receive(port, request) {
  queue = queue.then(async () => {
    const reply = await handle(request);
    // The port throws once the host has gone away
    try {
      port.postMessage({ id: request.id, ...reply });
    } catch (error) {
      console.warn('reply not delivered', error);
    }
  });
}

async function handle({ method, params }) {
  try {
    if (method === 'tree') return { result: await snapshot() };
    if (method === 'apply') return { result: await apply(params) };
    if (method === 'open') return { result: await open(params) };
    throw new RequestError('invalid', `unknown method: ${method}`);
  } catch (error) {
    const code = error instanceof InvalidError ? 'invalid' : (error.code ?? 'internal');
    return { error: { code, message: error.message } };
  }
}

function toNode({ id, title, url, dateAdded, children }) {
  if (url !== undefined) return { id, title, url, dateAdded };
  return { id, title, dateAdded, children: (children ?? []).map(toNode) };
}

async function snapshot() {
  const [top] = await chrome.bookmarks.getTree();
  const roots = top.children.filter((node) => !node.unmodifiable).map(toNode);
  return { rev: await revision(roots), roots };
}

async function revision(roots) {
  const strip = ({ id, title, url, children }) => [id, title, url, children?.map(strip)];
  const bytes = new TextEncoder().encode(JSON.stringify(roots.map(strip)));
  const digest = await crypto.subtle.digest('SHA-256', bytes);
  return hex(new Uint8Array(digest));
}

async function apply({ rev, roots }) {
  const current = await snapshot();
  if (current.rev !== rev) throw new RequestError('conflict', 'bookmarks changed since they were read');
  const ops = plan(current.roots, roots);
  const keys = new Map();
  let done = 0;
  try {
    for (const op of ops) {
      await execute(op, keys);
      done++;
    }
    return await snapshot();
  } catch (error) {
    if (done === 0) throw error;
    throw new RequestError('partial', `applied ${done} of ${ops.length} operations: ${error.message}`);
  }
}

async function execute(op, keys) {
  const resolve = (ref) => keys.get(ref) ?? ref;
  switch (op.op) {
    case 'create': {
      const { key, parentId, index, title, url } = op;
      const created = await chrome.bookmarks.create({ parentId: resolve(parentId), index, title, url });
      keys.set(key, created.id);
      return;
    }
    case 'move':
      await chrome.bookmarks.move(op.id, { parentId: resolve(op.parentId), index: op.index });
      return;
    case 'update':
      await chrome.bookmarks.update(op.id, op.changes);
      return;
    case 'remove':
      await (op.folder ? chrome.bookmarks.removeTree(op.id) : chrome.bookmarks.remove(op.id));
      return;
    default:
      throw new RequestError('internal', `unknown op: ${op.op}`);
  }
}

async function open({ url }) {
  const windows = await chrome.windows.getAll({ windowTypes: ['normal'] });
  if (windows.length === 0) {
    await chrome.windows.create({ url });
    return {};
  }
  const { windowId } = await chrome.tabs.create({ url });
  await chrome.windows.update(windowId, { focused: true });
  return {};
}

chrome.runtime.onMessage.addListener((message, _sender, respond) => {
  if (message.type !== 'connect') return false;
  connect().then(
    (profile) => respond({ host: HOST, profile }),
    (error) => respond({ error: error.message }),
  );
  return true;
});
chrome.action.onClicked.addListener(() =>
  chrome.windows.create({ url: 'terminal.html', type: 'popup', width: 1100, height: 800 }),
);
chrome.alarms.create(ALARM, { periodInMinutes: 0.5 });
chrome.alarms.onAlarm.addListener(connect);
chrome.runtime.onStartup.addListener(connect);
chrome.runtime.onInstalled.addListener(connect);
connect();
