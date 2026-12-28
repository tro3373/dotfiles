/**
 * @typedef {{ id?: string, title: string, url?: string, children?: Node[], dateAdded?: number }} Node
 *   フォルダは children、ブックマークは url を持つ。id の無いノードは新規
 * @typedef {{ op: 'create', key: string, parentId: string, index: number, title: string, url?: string }
 *   | { op: 'move', id: string, parentId: string, index: number }
 *   | { op: 'update', id: string, changes: { title?: string, url?: string } }
 *   | { op: 'remove', id: string, folder: boolean }} Op
 *   parentId は、実在の id か、先行する create の key
 */

/** 編集後の tree が適用できない。何も適用していない段階で投げる。 */
export class InvalidError extends Error {}

/**
 * current を desired にする操作列を、適用する順で返す。
 * index の数え方は chrome.bookmarks.move と同じで、同じ親の中の移動は抜く前の並びで数える。
 * @param {Node[]} current
 * @param {Node[]} desired 先頭の階層 (root) は current と同じ id・順序・題名
 * @returns {Op[]}
 * @throws {InvalidError}
 */
export function plan(current, desired) {
  const mirror = toMirror(current);
  validate(current, desired, mirror);

  /** @type {Op[]} */
  const ops = [];
  const kept = new Set();
  let created = 0;

  const create = (parentId, node, index) => {
    const key = `new:${++created}`;
    const fields = isFolder(node) ? { title: node.title } : { title: node.title, url: node.url };
    ops.push({ op: 'create', key, parentId, index, ...fields });
    mirror.set(key, { parentId, childIds: isFolder(node) ? [] : undefined, ...fields });
    mirror.get(parentId).childIds.splice(index, 0, key);
    return key;
  };

  const move = (id, parentId, index) => {
    ops.push({ op: 'move', id, parentId, index });
    const entry = mirror.get(id);
    const from = mirror.get(entry.parentId).childIds;
    const at = from.indexOf(id);
    from.splice(at, 1);
    const shifted = entry.parentId === parentId && at < index ? index - 1 : index;
    mirror.get(parentId).childIds.splice(shifted, 0, id);
    entry.parentId = parentId;
  };

  const update = (node) => {
    const entry = mirror.get(node.id);
    const changes = {};
    if (entry.title !== node.title) changes.title = node.title;
    if (entry.url !== node.url) changes.url = node.url;
    if (Object.keys(changes).length === 0) return;
    ops.push({ op: 'update', id: node.id, changes });
  };

  const reuse = (parentId, node, index, stay) => {
    if (!stay.has(node.id)) move(node.id, parentId, index);
    update(node);
    return node.id;
  };

  const placeChildren = (parentId, nodes) => {
    const stay = stationaryIds(mirror.get(parentId).childIds, nodes);
    const folders = [];
    let previous;
    for (const node of nodes) {
      const siblings = mirror.get(parentId).childIds;
      const index = previous === undefined ? 0 : siblings.indexOf(previous) + 1;
      previous = node.id === undefined ? create(parentId, node, index) : reuse(parentId, node, index, stay);
      kept.add(previous);
      if (isFolder(node)) folders.push([previous, node.children]);
    }
    for (const [id, children] of folders) placeChildren(id, children);
  };

  const removeUnkept = (id) => {
    for (const childId of mirror.get(id).childIds ?? []) {
      if (kept.has(childId)) {
        removeUnkept(childId);
        continue;
      }
      ops.push({ op: 'remove', id: childId, folder: mirror.get(childId).childIds !== undefined });
    }
  };

  for (const root of desired) placeChildren(root.id, root.children);
  for (const root of desired) removeUnkept(root.id);
  return ops;
}

const isFolder = (node) => Array.isArray(node.children);

function toMirror(roots) {
  const mirror = new Map();
  const add = (node, parentId) => {
    const childIds = node.children?.map((child) => child.id);
    mirror.set(node.id, { parentId, title: node.title, url: node.url, childIds });
    for (const child of node.children ?? []) add(child, node.id);
  };
  for (const root of roots) add(root, undefined);
  return mirror;
}

function validate(current, desired, mirror) {
  const sameRoots =
    Array.isArray(desired) &&
    desired.length === current.length &&
    desired.every((root, i) => root.id === current[i].id && root.title === current[i].title && isFolder(root));
  if (!sameRoots) throw new InvalidError('最上位のフォルダは変更できません');

  const seen = new Set();
  const check = (node) => {
    if (typeof node.title !== 'string') throw new InvalidError('題名の無いノードがあります');
    if (isFolder(node) === (typeof node.url === 'string')) {
      throw new InvalidError(`フォルダかブックマークか決まりません: ${node.title}`);
    }
    const entry = node.id === undefined ? undefined : mirror.get(node.id);
    if (node.id !== undefined) {
      if (!entry) throw new InvalidError(`存在しない id です: ${node.id}`);
      if (seen.has(node.id)) throw new InvalidError(`id が重複しています: ${node.id}`);
      if (isFolder(node) !== (entry.childIds !== undefined)) {
        throw new InvalidError(`フォルダとブックマークは入れ替えられません: ${node.title}`);
      }
      seen.add(node.id);
    }
    if (!isFolder(node) && node.url !== entry?.url && !URL.canParse(node.url)) {
      throw new InvalidError(`URL が正しくありません: ${node.url}`);
    }
    for (const child of node.children ?? []) check(child);
  };
  for (const root of desired) check(root);
}

/** 既に同じ親にいて並び順を保てる子。最長増加部分列を残すと、移動が最少になる。 */
function stationaryIds(childIds, nodes) {
  const position = new Map(childIds.map((id, i) => [id, i]));
  const present = nodes.filter((node) => position.has(node.id)).map((node) => node.id);
  const tails = [];
  const links = new Map();
  for (const id of present) {
    let low = 0;
    let high = tails.length;
    while (low < high) {
      const mid = (low + high) >> 1;
      if (position.get(tails[mid]) < position.get(id)) low = mid + 1;
      if (position.get(tails[mid]) >= position.get(id)) high = mid;
    }
    links.set(id, tails[low - 1]);
    tails[low] = id;
  }
  const stay = new Set();
  for (let id = tails.at(-1); id !== undefined; id = links.get(id)) stay.add(id);
  return stay;
}
