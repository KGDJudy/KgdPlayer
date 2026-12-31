'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');

const base = process.env.KGD_JS_DIR;
const home = require(path.join(base, 'core/HomeModel.js'));
const types = require(path.join(base, 'model/Types.js'));

function item(id, kind, extra) {
  return Object.assign({ id: id, sourceId: 's1', kind: kind, title: 'T-' + id }, extra || {});
}

test('home model constants: 30 minute wall rotation, 60 item page step, hero caps', () => {
  assert.equal(home.HOME_WALL_ROTATE_MS, 30 * 60 * 1000);
  assert.equal(home.PAGE_STEP, 60);
  assert.ok(home.HOME_HERO_MAX >= 3 && home.HOME_HERO_MAX <= 10);
  assert.ok(home.HOME_SHELF_LIMIT > 0 && home.HOME_SHELF_LIMIT <= 24);
  assert.ok(home.HOME_HERO_ROTATE_MS > 0);
  assert.ok(home.HOME_SHELF_MAX_LIBS >= 1);
});

test('rating text and artwork helpers', () => {
  assert.equal(home.ratingText(undefined), '');
  assert.equal(home.ratingText(0), '');
  assert.equal(home.ratingText(8.34), '★ 8.3');
  assert.equal(home.ratingText(8), '★ 8.0');
  assert.equal(home.ratingText(9.96), '★ 10.0');
  assert.equal(home.hasArtwork(item('a', types.Kinds.MOVIE)), false);
  assert.equal(home.hasArtwork(item('a', types.Kinds.MOVIE, { poster: 'http://p' })), true);
  assert.equal(home.hasArtwork(item('a', types.Kinds.MOVIE, { backdrop: 'http://b' })), true);
  assert.equal(home.posterMeta(item('a', types.Kinds.MOVIE, { year: '2023', rating: 8.5 })), '2023  ·  ★ 8.5');
  assert.equal(home.posterMeta(item('a', types.Kinds.MOVIE, {})), '');
});

test('homePool keeps video items with artwork, newest shelves first, deduped', () => {
  const shelves = [
    { library: { id: 'tv', title: '电视剧', type: 'tvshows' }, items: [
      item('s2', types.Kinds.SERIES, { poster: 'p2', backdrop: 'b2' }),
      item('song1', types.Kinds.SONG, { poster: 'p' }),
      item('noart', types.Kinds.MOVIE, {})
    ] },
    { library: { id: 'movie', title: '电影', type: 'movies' }, items: [
      item('m1', types.Kinds.MOVIE, { poster: 'p1' }),
      item('s2', types.Kinds.SERIES, { poster: 'p2', backdrop: 'b2' })
    ] }
  ];
  const latest = [
    item('s2', types.Kinds.SERIES, { poster: 'p2', backdrop: 'b2' }),
    item('m2', types.Kinds.MOVIE, { poster: 'p3' }),
    item('album1', types.Kinds.ALBUM, { poster: 'p4' })
  ];
  const resume = [
    item('e1', types.Kinds.EPISODE, { poster: 'p5', progress: 0.4 })
  ];
  const pool = home.homePool(shelves, latest, resume);
  assert.deepEqual(pool.map(function (x) { return x.id; }), ['s2', 'm1', 'e1', 'm2']);
});

test('pickHeroItems ranks by rating/backdrop, respects the limit and never mutates the pool', () => {
  const a = item('a', types.Kinds.MOVIE, { rating: 6, backdrop: 'b', overview: 'o' });
  const b = item('b', types.Kinds.MOVIE, { rating: 8.5 });
  const c = item('c', types.Kinds.MOVIE, { rating: 9, backdrop: 'b' });
  const d = item('d', types.Kinds.MOVIE, { rating: 9, backdrop: 'b', overview: 'long' });
  const pool = [a, b, c, d];
  const top = home.pickHeroItems(pool, 2);
  assert.deepEqual(top.map(function (x) { return x.id; }), ['d', 'c']);
  assert.deepEqual(pool.map(function (x) { return x.id; }), ['a', 'b', 'c', 'd']);
  assert.equal(home.pickHeroItems(pool, 10).length, 4);
  assert.equal(home.pickHeroItems([], 5).length, 0);
  assert.equal(home.pickHeroItems(pool, 0).length, 0);
});

test('nextWallIndex returns a valid index and never the current one for multi-item pools', () => {
  assert.equal(home.nextWallIndex(0, 0, 0.5), -1);
  assert.equal(home.nextWallIndex(1, 0, 0.5), 0);
  assert.equal(home.nextWallIndex(5, -1, 0), 0);
  assert.equal(home.nextWallIndex(5, -1, 0.999), 4);
  assert.equal(home.nextWallIndex(4, 1, 0.3), 2); // would be 1 -> bumped to 2
  assert.equal(home.nextWallIndex(4, 3, 0.9), 0); // would be 3 -> wraps to 0
  for (let i = 0; i < 100; i++) {
    const rnd = i / 100;
    const idx = home.nextWallIndex(7, 2, rnd);
    assert.ok(idx >= 0 && idx < 7);
    assert.notEqual(idx, 2);
  }
  assert.equal(home.nextWallIndex(4, 0, -3), 1);
  assert.equal(home.nextWallIndex(4, 0, 5), 1);
});

test('shelfRowItems filters to video kinds, dedupes and caps the row', () => {
  const items = [
    item('m1', types.Kinds.MOVIE, { poster: 'p' }),
    item('a1', types.Kinds.ALBUM, { poster: 'p' }),
    item('m2', types.Kinds.MOVIE, { poster: 'p' }),
    item('m1', types.Kinds.MOVIE, { poster: 'p' }),
    item('tv', types.Kinds.SERIES, { poster: 'p' })
  ];
  assert.deepEqual(home.shelfRowItems(items, 10).map(function (x) { return x.id; }), ['m1', 'm2', 'tv']);
  assert.equal(home.shelfRowItems(items, 2).length, 2);
});

test('music lists page 20 rows at a time with clamped page indexes', () => {
  assert.equal(home.MUSIC_PAGE_SIZE, 20);
  assert.equal(home.ALL_SONGS_SOURCE_MAX, 5000);
  const list = [];
  for (let i = 0; i < 45; i++) { list.push(item('s' + i, types.Kinds.SONG)); }
  assert.equal(home.pageCount(0, 20), 1);
  assert.equal(home.pageCount(45, 20), 3);
  assert.equal(home.clampPage(-2, 45, 20), 0);
  assert.equal(home.clampPage(9, 45, 20), 2);
  assert.equal(home.clampPage(1, 45, 20), 1);
  assert.equal(home.pageSlice(list, 0, 20).length, 20);
  assert.equal(home.pageSlice(list, 2, 20).length, 5);
  assert.equal(home.pageSlice(list, 2, 20)[0].id, 's40');
  assert.equal(home.pageSlice(list, 99, 20)[0].id, 's40');
  assert.deepEqual(home.pageSlice([], 0, 20), []);
  assert.equal(home.pageOffset(0, 45, 20), 0);
  assert.equal(home.pageOffset(1, 45, 20), 20);
  assert.equal(home.pageOffset(5, 45, 20), 40);
  assert.equal(home.pageSlice(list, 1, 0).length, 0);
});

test('pagination windows: 60 per step, load more grows to the total', () => {
  const list = [];
  for (let i = 0; i < 130; i++) { list.push(item('i' + i, types.Kinds.SONG)); }
  assert.equal(home.initialPageVisible(0), 0);
  assert.equal(home.initialPageVisible(23), 23);
  assert.equal(home.initialPageVisible(130), 60);
  assert.equal(home.visibleWindow(list, 60).length, 60);
  assert.equal(home.visibleWindow(list, 130).length, 130);
  assert.equal(home.moreRemaining(130, 60), 70);
  let visible = home.initialPageVisible(130);
  visible = home.nextPageVisible(visible, 130);
  assert.equal(visible, 120);
  assert.equal(home.moreRemaining(130, visible), 10);
  visible = home.nextPageVisible(visible, 130);
  assert.equal(visible, 130);
  assert.equal(home.moreRemaining(130, visible), 0);
  assert.equal(home.initialPageVisible(600), 60);
});
