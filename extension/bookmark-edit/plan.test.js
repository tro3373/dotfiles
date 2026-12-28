import { test } from 'node:test';
import assert from 'node:assert/strict';
import { plan, InvalidError } from './plan.js';

/** chrome.bookmarks の index の意味論を持つ in-memory の tree に操作を適用する。 */
function apply(roots, ops) {
  const tree = structuredClone(roots);
  const nodes = new Map();
  const parents = new Map();
  const register = (node, parent) => {
    nodes.set(node.id, node);
    parents.set(node.id, parent);
    for (const child of node.children ?? []) register(child, node);
  };
  for (const root of tree) register(root, undefined);
  const keys = new Map();
  const resolve = (ref) => {
    const node = nodes.get(keys.get(ref) ?? ref);
    assert.ok(node, `unknown ref ${ref}`);
    return node;
  };
  const insert = (parent, index, node) => {
    assert.ok(index >= 0 && index <= parent.children.length, `index ${index} out of range`);
    parent.children.splice(index, 0, node);
    parents.set(node.id, parent);
  };
  const detach = (node) => {
    const siblings = parents.get(node.id).children;
    siblings.splice(siblings.indexOf(node), 1);
  };
  let serial = 0;
  for (const op of ops) {
    if (op.op === 'create') {
      const node = { id: `c${++serial}`, title: op.title };
      if (op.url === undefined) node.children = [];
      if (op.url !== undefined) node.url = op.url;
      nodes.set(node.id, node);
      keys.set(op.key, node.id);
      insert(resolve(op.parentId), op.index, node);
      continue;
    }
    const node = resolve(op.id);
    if (op.op === 'update') {
      Object.assign(node, op.changes);
      continue;
    }
    if (op.op === 'remove') {
      assert.equal(op.folder, node.children !== undefined);
      detach(node);
      const drop = (n) => {
        nodes.delete(n.id);
        for (const child of n.children ?? []) drop(child);
      };
      drop(node);
      continue;
    }
    const parent = resolve(op.parentId);
    for (let p = parent; p; p = parents.get(p.id)) assert.notEqual(p, node, 'cycle');
    const before = parents.get(node.id).children.indexOf(node);
    const sameParent = parents.get(node.id) === parent;
    detach(node);
    insert(parent, sameParent && before < op.index ? op.index - 1 : op.index, node);
  }
  return tree;
}

/** 新規ノードの id は実行するまで決まらないので、比較では落とす。 */
function shape(roots, existing) {
  return roots.map(({ id, title, url, children }) => ({
    id: existing.has(id) ? id : undefined,
    title,
    url,
    children: children && shape(children, existing),
  }));
}

function ids(roots, found = new Set()) {
  for (const node of roots) {
    if (node.id !== undefined) found.add(node.id);
    ids(node.children ?? [], found);
  }
  return found;
}

const folder = (id, title, children = []) => ({ id, title, children });
const mark = (id, title, url = `https://example.com/${id}`) => ({ id, title, url });
const roots = (...children) => [folder('1', 'bar', children), folder('2', 'other')];

function check(current, desired) {
  const ops = plan(current, desired);
  assert.deepEqual(shape(apply(current, ops), ids(current)), shape(desired, ids(current)));
  return ops;
}

const abcd = () => [mark('a', 'a'), mark('b', 'b'), mark('c', 'c'), mark('d', 'd')];
const [a, b, c, d] = abcd();

for (const [name, current, desired, expected] of [
  ['変更が無ければ何もしない', roots(...abcd()), roots(...abcd()), []],
  ['先頭を末尾へ移すのは 1 回の move', roots(...abcd()), roots(b, c, d, a), [{ op: 'move', id: 'a', parentId: '1', index: 4 }]],
  ['末尾を先頭へ移すのは 1 回の move', roots(...abcd()), roots(d, a, b, c), [{ op: 'move', id: 'd', parentId: '1', index: 0 }]],
  ['題名だけの変更は題名だけを送る', roots(a), roots(mark('a', 'A')), [{ op: 'update', id: 'a', changes: { title: 'A' } }]],
  [
    'URL だけの変更は URL だけを送る',
    roots(a),
    roots(mark('a', 'a', 'https://new.example/')),
    [{ op: 'update', id: 'a', changes: { url: 'https://new.example/' } }],
  ],
  [
    '消すフォルダから出した子は、削除より前に移す',
    roots(folder('f', 'f', [a, b])),
    roots(a),
    [
      { op: 'move', id: 'a', parentId: '1', index: 0 },
      { op: 'remove', id: 'f', folder: true },
    ],
  ],
  [
    '新しいフォルダの中身は、仮の key を親にする',
    roots(a),
    roots({ title: 'n', children: [a, { title: 'm', url: 'https://m.example/' }] }),
    [
      { op: 'create', key: 'new:1', parentId: '1', index: 0, title: 'n' },
      { op: 'move', id: 'a', parentId: 'new:1', index: 0 },
      { op: 'create', key: 'new:2', parentId: 'new:1', index: 1, title: 'm', url: 'https://m.example/' },
    ],
  ],
]) {
  test(name, () => assert.deepEqual(check(current, desired), expected));
}

test('親子を入れ替えても循環しない', () => {
  const current = roots(folder('p', 'p', [folder('q', 'q', [a])]));
  check(current, roots(folder('q', 'q', [folder('p', 'p', [a])])));
});

test('変えていない URL は、解析できなくても他の編集を止めない', () => {
  const odd = mark('a', 'a', 'odd url');
  check(roots(odd, b), roots(odd, mark('b', 'B')));
});

for (const [name, desired] of [
  ['root の題名を変える', [folder('1', 'x', [a]), folder('2', 'other')]],
  ['root の順を変える', [folder('2', 'other'), folder('1', 'bar', [a])]],
  ['root を消す', [folder('1', 'bar', [a])]],
  ['root を足す', [...roots(a), folder(undefined, 'n')]],
  ['未知の id', roots(mark('zz', 'z'))],
  ['id の重複', roots(a, a)],
  ['root の id を子にする', roots(a, folder('2', 'other'))],
  ['ブックマークをフォルダにする', roots(folder('a', 'a'))],
  ['url も children も持つ', roots({ ...a, children: [] })],
  ['url も children も無い', roots({ title: 'n' })],
  ['解析できない URL', roots(a, { title: 'n', url: 'nope' })],
]) {
  test(`適用できない編集は、操作を返さず投げる: ${name}`, () => {
    assert.throws(() => plan(roots(a), desired), InvalidError);
  });
}

function random(seed) {
  let state = seed;
  return (n) => {
    state = (state * 48271) % 2147483647;
    return state % n;
  };
}

function randomTree(rand) {
  let serial = 0;
  const build = (depth) =>
    Array.from({ length: rand(6) }, () => {
      const id = `n${++serial}`;
      return depth < 3 && rand(3) === 0 ? folder(id, id, build(depth + 1)) : mark(id, id);
    });
  return [folder('1', 'bar', build(0)), folder('2', 'other', build(0))];
}

function folders(node, found = []) {
  if (!node.children) return found;
  found.push(node);
  for (const child of node.children) folders(child, found);
  return found;
}

function randomEdit(current, rand) {
  const desired = structuredClone(current);
  const all = () => desired.flatMap((root) => folders(root));
  const pick = () => {
    const filled = all().filter((f) => f.children.length > 0);
    if (filled.length === 0) return undefined;
    const parent = filled[rand(filled.length)];
    return { parent, at: rand(parent.children.length) };
  };
  const put = (node, targets) => {
    const target = targets[rand(targets.length)];
    target.children.splice(rand(target.children.length + 1), 0, node);
  };
  const edits = [
    () => put(rand(2) ? { title: 'new', url: 'https://new.example/' } : { title: 'new', children: [] }, all()),
    () => {
      const found = pick();
      if (found) found.parent.children.splice(found.at, 1);
    },
    () => {
      const found = pick();
      if (!found) return;
      const [node] = found.parent.children.splice(found.at, 1);
      const inside = new Set(folders(node));
      put(node, all().filter((f) => !inside.has(f)));
    },
    () => {
      const found = pick();
      if (found) found.parent.children[found.at].title += "'";
    },
    () => {
      const found = pick();
      const node = found?.parent.children[found.at];
      if (node?.url) node.url += 'x';
    },
  ];
  for (let i = rand(8) + 1; i > 0; i--) edits[rand(edits.length)]();
  return desired;
}

function index(tree) {
  const found = new Map();
  const walk = (node, parentId) => {
    if (node.id !== undefined) found.set(node.id, { ...node, parentId });
    for (const child of node.children ?? []) walk(child, node.id);
  };
  for (const root of tree) walk(root, undefined);
  return found;
}

function longestIncreasing(values) {
  const best = values.map(() => 1);
  values.forEach((v, i) => {
    for (let j = 0; j < i; j++) if (values[j] < v) best[i] = Math.max(best[i], best[j] + 1);
  });
  return Math.max(0, ...best);
}

function fewestMoves(current, desired) {
  const before = index(current);
  const childIds = new Map([...before.values()].map((n) => [n.id, n.children?.map((c) => c.id) ?? []]));
  let moves = 0;
  const walk = (node) => {
    if (!node.children) return;
    const existing = node.children.filter((c) => c.id !== undefined);
    const positions = existing
      .filter((c) => before.get(c.id).parentId === node.id)
      .map((c) => childIds.get(node.id).indexOf(c.id));
    moves += existing.length - longestIncreasing(positions);
    node.children.forEach(walk);
  };
  desired.forEach(walk);
  return moves;
}

test('ランダムな tree と編集でも、適用結果は desired に一致し、触らないノードに操作が無い', () => {
  for (let seed = 1; seed <= 3000; seed++) {
    const rand = random(seed);
    const current = randomTree(rand);
    const desired = randomEdit(current, rand);
    const ops = check(current, desired);
    const before = index(current);
    const after = index(desired);
    const changed = [...after.keys()].filter(
      (id) => before.get(id).title !== after.get(id).title || before.get(id).url !== after.get(id).url,
    );
    const updated = ops.filter((op) => op.op === 'update').map((op) => op.id);
    assert.deepEqual(updated.sort(), changed.sort(), `seed ${seed}`);
    assert.equal(ops.filter((op) => op.op === 'move').length, fewestMoves(current, desired), `seed ${seed}`);
    for (const op of ops.filter((o) => o.op === 'remove')) assert.ok(!after.has(op.id), `seed ${seed}`);
  }
});
