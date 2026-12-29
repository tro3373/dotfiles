// 実 Chrome・実 host・実 nvim を通す確認。`node extension/bookmark-edit/test/live.mjs` で流す。
// Chrome は使い捨ての user data dir と HOME で 2 つ起動する。
import { execFileSync, spawn } from 'node:child_process';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import { isDeepStrictEqual } from 'node:util';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const extension = dirname(here);
const conf = join(extension, '../../apps/nvim/nvim');
const CHROME =
  process.env.CHROME_BIN ??
  (process.platform === 'darwin'
    ? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
    : 'google-chrome-stable');
const EXTENSION_ID = 'nfghnghmjgenhjinoljbmelnampckilb';

const REPLY_MS = 20000;

let failed = 0;
function claim(name, ok, detail) {
  console.log(`${ok ? 'PASS' : 'FAIL'} - ${name}`);
  if (ok) return;
  failed++;
  if (detail !== undefined) console.log(`       ${JSON.stringify(detail)}`);
}

async function until(what, probe) {
  for (let i = 0; i < 200; i++) {
    const value = await probe();
    if (value) return value;
    await sleep(100);
  }
  throw new Error(`timed out: ${what}`);
}

const chromes = [];

async function launch(userDataDir, env) {
  const child = spawn(
    CHROME,
    [
      '--headless=new',
      `--user-data-dir=${userDataDir}`,
      '--remote-debugging-pipe',
      '--enable-unsafe-extension-debugging',
      '--no-first-run',
      '--password-store=basic',
      'about:blank',
    ],
    { stdio: ['ignore', 'ignore', 'ignore', 'pipe', 'pipe'], env },
  );
  chromes.push(child);
  const waiting = new Map();
  let buffer = '';
  let serial = 0;
  child.stdio[4].setEncoding('utf8');
  child.stdio[4].on('data', (chunk) => {
    buffer += chunk;
    for (let end = buffer.indexOf('\0'); end >= 0; end = buffer.indexOf('\0')) {
      const message = JSON.parse(buffer.slice(0, end));
      buffer = buffer.slice(end + 1);
      const waiter = waiting.get(message.id);
      if (!waiter) continue;
      waiting.delete(message.id);
      if (message.error) waiter.reject(new Error(message.error.message));
      if (!message.error) waiter.resolve(message.result);
    }
  });
  const send = (method, params = {}, sessionId) =>
    new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error(`no reply in ${REPLY_MS} ms: ${method}`)), REPLY_MS);
      const settle = (done) => (value) => {
        clearTimeout(timer);
        done(value);
      };
      waiting.set(++serial, { resolve: settle(resolve), reject: settle(reject) });
      child.stdio[3].write(`${JSON.stringify({ id: serial, method, params, sessionId })}\0`);
    });

  const sockets = join(env.HOME, '.cache/chrome-bookmark-edit');
  const served = () => (existsSync(sockets) ? readdirSync(sockets) : []);
  const others = served();
  await send('Extensions.loadUnpacked', { path: extension });
  const socket = await until('host socket', () => served().find((name) => !others.includes(name)));
  const target = await until('service worker', async () => {
    const { targetInfos } = await send('Target.getTargets');
    return targetInfos.find((t) => t.type === 'service_worker' && t.url.includes(EXTENSION_ID));
  });
  const { sessionId } = await send('Target.attachToTarget', { targetId: target.targetId, flatten: true });
  const run = async (session, expression) => {
    const reply = await send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true }, session);
    if (reply.exceptionDetails) throw new Error(reply.exceptionDetails.exception.description);
    return reply.result.value;
  };
  const evaluate = (body) => run(sessionId, `(async () => { ${body} })()`);
  const openTab = async (url) => {
    const { targetId } = await send('Target.createTarget', { url });
    const page = await send('Target.attachToTarget', { targetId, flatten: true });
    const read = (expression) => run(page.sessionId, expression);
    return {
      url: () => read('location.href'),
      title: () => read('document.title'),
      asksBeforeClosing: () => read("!dispatchEvent(new Event('beforeunload', { cancelable: true }))"),
      paste: (text) =>
        read(`(() => {
          const clipboardData = new DataTransfer();
          clipboardData.setData('text/plain', ${JSON.stringify(text)});
          const paste = new ClipboardEvent('paste', { clipboardData, bubbles: true, cancelable: true });
          document.querySelector('.xterm-helper-textarea').dispatchEvent(paste);
        })()`),
      screen: () => read("document.querySelector('.xterm-rows')?.innerText ?? ''"),
      type: (text) => send('Input.insertText', { text }, page.sessionId),
      press: async (key, code) => {
        const event = { key, windowsVirtualKeyCode: code };
        await send('Input.dispatchKeyEvent', { type: 'rawKeyDown', ...event }, page.sessionId);
        await send('Input.dispatchKeyEvent', { type: 'keyUp', ...event }, page.sessionId);
      },
      exists: async () => (await send('Target.getTargets')).targetInfos.some((t) => t.targetId === targetId),
    };
  };
  return {
    evaluate,
    openTab,
    tree: () => evaluate('return (await chrome.bookmarks.getTree())[0].children'),
    pages: async () => {
      const { targetInfos } = await send('Target.getTargets');
      return targetInfos.filter((t) => t.type === 'page').map((t) => t.url);
    },
    profile: socket.replace(/\.sock$/, ''),
  };
}

const SEED = `
  const add = async (parentId, [title, content]) => {
    const url = typeof content === 'string' ? content : undefined;
    const node = await chrome.bookmarks.create({ parentId, title, url });
    for (const child of url === undefined ? content : []) await add(node.id, child);
  };
  const [top] = await chrome.bookmarks.getTree();
  for (const item of [
    ['Work', [['Wiki', 'https://wiki.example/'], ['Obsolete', 'https://obsolete.example/'], ['Keep', 'https://keep.example/']]],
    ['Personal', []],
    ['Alpha', 'https://alpha.example/'],
    ['Beta', 'https://beta.example/'],
    ['Gamma', 'https://gamma.example/'],
    ['two  spaces ', 'https://odd.example/'],
    ['let', 'javascript:void 0; alert(1)'],
    ['', 'https://untitled.example/'],
  ]) await add(top.children[0].id, item);
`;

/** title の path ("bar/Work/Wiki") => ノード */
function byPath(roots) {
  const found = new Map();
  const walk = (node, path) => {
    found.set(path, node);
    for (const child of node.children ?? []) walk(child, `${path}/${child.title || child.url}`);
  };
  roots.forEach((root, i) => walk(root, i === 0 ? 'bar' : `root${i}`));
  return found;
}

const childNames = (node) => (node?.children ?? []).map((child) => child.title || child.url);

const DRIVER = String.raw`
vim.opt.rtp:prepend(vim.env.live_conf)
local notes = {}
vim.notify = function(msg)
  notes[#notes + 1] = msg
end
vim.fn.confirm = function(msg)
  notes[#notes + 1] = msg
  return 1
end
require("features.chrome_bookmarks")

local function lines()
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end
local function lnum(part)
  for i, line in ipairs(lines()) do
    if line:find(part, 1, true) then
      return i
    end
  end
  error("no line: " .. part .. "\n" .. table.concat(notes, "\n"))
end
local function replace(part, from, to)
  local i = lnum(part)
  local line = lines()[i]:gsub(vim.pesc(from), (to:gsub("%%", "%%%%")))
  vim.api.nvim_buf_set_lines(0, i - 1, i, false, { line })
end
local function take(part)
  local i = lnum(part)
  local line = lines()[i]
  vim.api.nvim_buf_set_lines(0, i - 1, i, false, {})
  return line
end
local function report()
  vim.fn.writefile({ vim.json.encode({ notes = notes, modified = #vim.fn.getbufinfo({ bufmodified = 1 }) > 0, lines = lines() }) }, vim.env.live_out)
end

local function press(part, keys)
  vim.api.nvim_win_set_cursor(0, { lnum(part), 0 })
  vim.cmd("normal " .. vim.keycode(keys))
end

local function edit()
  replace(" Alpha", "Alpha", "Alpha renamed")
  replace(" Beta", "https://beta.example/", "https://beta.example/changed")
  local gamma = take(" Gamma")
  local at = lnum(" Alpha renamed")
  vim.api.nvim_buf_set_lines(0, at - 1, at - 1, false, { gamma })
  press(" Work/", "<CR>")
  local wiki = take(" Wiki")
  take(" Obsolete")
  press(" Keep", "<CR>")
  press(" Keep", "-")
  press(" Personal/", "<CR>")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { wiki, "Added    https://added.example/", "New folder/" })
  vim.cmd("write")
  press(" New folder/", "<CR>")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "Inner    https://inner.example/" })
end

local function conflict()
  press(" Work/", "<CR>")
  replace(" Keep", "Keep", "Keep mine")
  vim.fn.writefile({}, vim.env.live_opened)
  assert(vim.wait(20000, function()
    return vim.uv.fs_stat(vim.env.live_go) ~= nil
  end, 50))
end

vim.cmd("ChromeBookmarks " .. vim.env.live_profile)
vim.cmd("normal " .. vim.keycode("<CR>"))
;({ edit = edit, conflict = conflict })[vim.env.live_scenario]()
vim.cmd("write")
report()
vim.cmd("qa!")
`;

async function main() {
  const root = await mkdtemp(join(tmpdir(), 'bookmark-edit-live-'));
  try {
    await verify(root);
  } finally {
    for (const child of chromes) child.kill();
    await Promise.all(
      chromes.map((child) => child.exitCode ?? child.signalCode ?? new Promise((done) => child.once('exit', done))),
    );
    await rm(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
  }
  process.exitCode = failed ? 1 : 0;
}

async function verify(root) {
  const home = join(root, 'home');
  await mkdir(home);
  const env = { ...process.env, HOME: home };
  for (const name of ['XDG_CONFIG_HOME', 'XDG_CACHE_HOME', 'XDG_STATE_HOME', 'XDG_DATA_HOME', 'CHROME_PROFILE']) {
    delete env[name];
  }

  const browsers = [];
  for (const name of ['edited', 'other']) {
    const userDataDir = join(root, name);
    execFileSync(join(extension, 'install.sh'), { env: { ...env, CHROME_USER_DATA_DIR: userDataDir } });
    const browser = await launch(userDataDir, env);
    await browser.evaluate(SEED);
    browsers.push(browser);
  }
  const [edited, other] = browsers;
  const { profile } = edited;

  const driver = join(root, 'driver.lua');
  await writeFile(driver, DRIVER);
  const nvim = (scenario) => {
    const out = join(root, `${scenario}.json`);
    const child = spawn('nvim', ['--headless', '--clean', '-l', driver], {
      stdio: ['ignore', 'inherit', 'inherit'],
      timeout: 60000,
      env: {
        ...env,
        live_conf: conf,
        live_profile: profile,
        live_scenario: scenario,
        live_out: out,
        live_opened: join(root, 'opened'),
        live_go: join(root, 'go'),
      },
    });
    const done = new Promise((resolve, reject) => {
      child.once('error', reject);
      child.once('exit', (code) => {
        if (code !== 0) return reject(new Error(`nvim ${scenario} exited with ${code}`));
        resolve(JSON.parse(readFileSync(out, 'utf8')));
      });
    });
    return done;
  };

  const before = byPath(await edited.tree());
  const otherBefore = await other.tree();
  const result = await nvim('edit');
  const tree = await edited.tree();
  const after = byPath(tree);

  claim(':w succeeds and leaves every buffer unmodified', !result.modified, result.notes);
  claim('add: a bookmark is created', after.get('bar/Personal/Added')?.url === 'https://added.example/');
  claim(
    'add: a folder and its child are created',
    after.get('bar/Personal/New folder/Inner')?.url === 'https://inner.example/',
  );
  claim('rename is reflected', after.has('bar/Alpha renamed') && !after.has('bar/Alpha'));
  claim('URL change is reflected', after.get('bar/Beta')?.url === 'https://beta.example/changed');
  claim('move across folders is reflected', after.has('bar/Personal/Wiki') && !after.has('bar/Work/Wiki'));
  claim(
    'reorder is reflected',
    isDeepStrictEqual(childNames(after.get('bar')), [
      'Work',
      'Personal',
      'Gamma',
      'Alpha renamed',
      'Beta',
      'two  spaces ',
      'let',
      'https://untitled.example/',
    ]) && isDeepStrictEqual(childNames(after.get('bar/Personal')), ['Wiki', 'Added', 'New folder']),
    [childNames(after.get('bar')), childNames(after.get('bar/Personal'))],
  );
  claim(
    'delete is reflected',
    !after.has('bar/Work/Obsolete') && isDeepStrictEqual(childNames(after.get('bar/Work')), ['Keep']),
  );

  const same = (from, to) => {
    const [a, b] = [before.get(from), after.get(to)];
    return a && b && a.id === b.id && a.dateAdded === b.dateAdded;
  };
  const untouched = ['Work', 'Personal', 'Work/Keep', 'two  spaces ', 'let', 'https://untitled.example/'];
  claim(
    'untouched nodes keep id, dateAdded, title and URL',
    untouched.every((path) => {
      const [a, b] = [before.get(`bar/${path}`), after.get(`bar/${path}`)];
      return same(`bar/${path}`, `bar/${path}`) && a.title === b.title && a.url === b.url;
    }),
  );
  claim('moved node keeps its id', same('bar/Work/Wiki', 'bar/Personal/Wiki') && same('bar/Gamma', 'bar/Gamma'));
  claim('renamed node keeps its id', same('bar/Alpha', 'bar/Alpha renamed'));
  claim('URL-changed node keeps its id', same('bar/Beta', 'bar/Beta'));
  claim('the other profile is unchanged', isDeepStrictEqual(await other.tree(), otherBefore));
  const [pages, otherPages] = [await edited.pages(), await other.pages()];
  claim(
    'Enter on a bookmark opens it only in the edited profile',
    pages.includes('https://keep.example/') && !otherPages.includes('https://keep.example/'),
    [pages, otherPages],
  );

  const backups = join(home, '.local/state/nvim/chrome-bookmarks', profile);
  const names = existsSync(backups) ? readdirSync(backups) : [];
  claim(
    'a backup HTML with the previous bookmarks exists',
    names
      .map((name) => readFileSync(join(backups, name), 'utf8'))
      .some(
        (html) =>
          html.startsWith('<!DOCTYPE NETSCAPE-Bookmark-file-1>') &&
          html.includes('https://obsolete.example/') &&
          html.includes('>Alpha</A>'),
      ),
    names,
  );

  const pending = nvim('conflict');
  await Promise.race([until('nvim to open the buffer', () => existsSync(join(root, 'opened'))), pending]);
  await edited.evaluate(`
    const [top] = await chrome.bookmarks.getTree();
    await chrome.bookmarks.create({ parentId: top.children[0].id, title: 'From Chrome', url: 'https://chrome.example/' });
  `);
  const changed = await edited.tree();
  await writeFile(join(root, 'go'), '');
  const blocked = await pending;
  claim(
    'a change made in Chrome after opening blocks :w',
    blocked.modified && blocked.notes.some((note) => note.includes('保存しませんでした')),
    blocked.notes,
  );
  claim('the blocked :w changes nothing in Chrome', isDeepStrictEqual(await edited.tree(), changed));

  await verifyTab(edited, home);
}

async function verifyTab(browser, home) {
  const config = join(home, '.config/nvim');
  await mkdir(config, { recursive: true });
  await writeFile(
    join(config, 'init.lua'),
    `vim.opt.rtp:prepend(${JSON.stringify(conf)})\nvim.cmd.syntax("enable")\nrequire("features.chrome_bookmarks")\n`,
  );
  const [ENTER, ESCAPE] = [
    ['Enter', 13],
    ['Escape', 27],
  ];
  const [{ title: bar }] = await browser.tree();
  const tab = await browser.openTab('chrome://bookmarks/');
  const shows = async (text) => {
    const shown = async () => (await tab.screen()).includes(text);
    await until(`"${text}" on the screen`, shown).catch(async (error) => {
      throw new Error(`${error.message}\n${await tab.screen()}`);
    });
  };

  await shows(`${bar}/`);
  claim(
    'chrome://bookmarks shows the nvim screen',
    (await tab.url()) === `chrome-extension://${EXTENSION_ID}/terminal.html`,
    await tab.url(),
  );

  await tab.press(...ENTER);
  await shows('Alpha renamed');
  await tab.type('GoFrom tab    https://tab.example/');
  await tab.press(...ESCAPE);
  await until('the unsaved mark', async () => (await tab.title()).startsWith('● '));
  claim('the tab title marks unsaved edits', true);
  claim('closing with unsaved edits asks first', await tab.asksBeforeClosing());

  await tab.type(':w');
  await tab.press(...ENTER);
  await shows('[Y]es');
  await tab.type('y');
  const saved = await until('the bookmark', async () => byPath(await browser.tree()).get('bar/From tab'));
  claim(':w in the tab is reflected', saved.url === 'https://tab.example/', saved);
  await tab.press(...ESCAPE);
  await until('the unsaved mark to go', async () => !(await tab.title()).startsWith('● '));
  claim('the mark goes away after :w', true);
  claim('closing without edits does not ask', !(await tab.asksBeforeClosing()));

  const pwned = join(home, 'pwned');
  await tab.type('Go');
  await tab.paste(`pasted text\x1b[201~\x1b:call writefile([], "${pwned}")\r`);
  await shows('pasted text');
  await sleep(500);
  claim('a pasted end-of-paste sequence does not run as keys', !existsSync(pwned));
  await tab.press(...ESCAPE);
  await tab.type(':e!');
  await tab.press(...ENTER);

  await tab.type(':qa!');
  await tab.press(...ENTER);
  await until('the tab to close', async () => !(await tab.exists()));
  claim(':qa! closes the tab', true);
}

await main();
