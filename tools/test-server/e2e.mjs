import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { setTimeout as wait } from 'node:timers/promises';

const [udid, appPath] = process.argv.slice(2);
const bundle = 'guru.junaid.player';
const port = 9330;
const simctl = (...args) => execFileSync('xcrun', ['simctl', ...args], { encoding: 'utf8' }).trim();

const send = async (command) => {
  const response = await fetch(`http://127.0.0.1:${port}/command`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(command),
  });

  return response.json().catch(() => ({ status: response.status }));
};

const until = async (label, check, attempts = 60) => {
  for (let attempt = 0; attempt < attempts; attempt += 1) {
    const value = await check();
    if (value) return value;
    await wait(200);
  }

  throw new Error(`Timed out: ${label}`);
};

const state = () => send({ type: 'getState' });
const stateWhere = (label, matches) => until(label, async () => {
  const current = await state();
  return current.type === 'state' && matches(current) ? current : null;
});

const step = async (label, run) => {
  await run();
  console.log(`PASS ${label}`);
};

const server = spawn(process.execPath, [new URL('server.mjs', import.meta.url).pathname, '--port', port], { stdio: ['pipe', 'ignore', 'inherit'] });

try {
  await until('server', () => fetch(`http://127.0.0.1:${port}/info`).then((r) => r.ok, () => false));

  try { simctl('uninstall', udid, bundle); } catch {}
  simctl('install', udid, appPath);
  const address = Buffer.from(JSON.stringify({ host: '127.0.0.1', port })).toString('hex');
  simctl('spawn', udid, 'defaults', 'write', bundle, 'remote.server', '-data', address);
  simctl('launch', udid, bundle);

  await step('connects and starts empty', async () => {
    const first = await stateWhere('connection', () => true);
    assert.equal(first.profileId, 'kids');
    assert.equal(first.videoId ?? null, null);
  });
  await step('empty playlist and no video are errors', async () => {
    assert.equal((await send({ type: 'next' })).reason, 'empty_playlist');
    assert.equal((await send({ type: 'play' })).reason, 'no_video');
  });
  await step('sync downloads every video', async () => {
    assert.equal((await send({ type: 'sync' })).type, 'downloading');
    await stateWhere('downloads', (s) => s.downloaded.length === 6);
  });
  await step('video outside the playlist is refused', async () => {
    assert.equal((await send({ type: 'load', videoId: 'reef' })).reason, 'not_in_profile');
    assert.equal((await send({ type: 'load', videoId: 'nope' })).reason, 'unknown_video');
  });

  const manifest = `${simctl('get_app_container', udid, bundle, 'data')}/Library/Application Support/Library/library.json`;
  simctl('terminate', udid, bundle);
  const library = JSON.parse(readFileSync(manifest, 'utf8'));
  library.profiles.find((p) => p.id === 'kids').videoIDs = ['reef', 'summit', 'night'];
  library.profiles.find((p) => p.id === 'me').videoIDs = ['harbour', 'trail'];
  writeFileSync(manifest, JSON.stringify(library));
  await wait(500);
  simctl('launch', udid, bundle);
  await step('relaunch keeps videos, reconnects and cues the first one', () => stateWhere('relaunch', (s) => s.downloaded.length === 6 && s.videoId === 'reef' && !s.playing));

  await step('load starts at a position', async () => {
    assert.equal((await send({ type: 'load', videoId: 'reef', position: 5, autoplay: true })).type, 'ok');
    await stateWhere('reef playing', (s) => s.videoId === 'reef' && s.playing && s.position >= 5 && s.position < 9);
  });
  await step('pause holds the position', async () => {
    await send({ type: 'pause' });
    const before = await stateWhere('paused', (s) => !s.playing);
    await wait(700);
    assert.ok(Math.abs((await state()).position - before.position) < 0.1);
  });
  await step('seek moves while paused', async () => {
    await send({ type: 'seek', position: 2 });
    await stateWhere('seek', (s) => Math.abs(s.position - 2) < 0.2 && !s.playing);
  });
  await step('next, previous and wrap-around', async () => {
    await send({ type: 'next' });
    await stateWhere('next', (s) => s.videoId === 'summit' && s.playing);
    await send({ type: 'previous' });
    await stateWhere('previous', (s) => s.videoId === 'reef');
    await send({ type: 'previous' });
    await stateWhere('wrap', (s) => s.videoId === 'night');
  });
  await step('video end plays the next one', async () => {
    await send({ type: 'load', videoId: 'summit', position: 6.5 });
    await stateWhere('autoplay next', (s) => s.videoId === 'night' && s.playing);
  });
  await step('repeat plays the same one again', async () => {
    await send({ type: 'setRepeat', mode: 'one' });
    await send({ type: 'load', videoId: 'summit', position: 6.5 });
    await stateWhere('near end', (s) => s.position > 6.4);
    await stateWhere('repeat', (s) => s.videoId === 'summit' && s.playing && s.position < 3);
  });
  await step('profile switch changes playlist and repeat mode', async () => {
    await send({ type: 'setProfile', profileId: 'me' });
    const me = await stateWhere('me', (s) => s.profileId === 'me' && s.videoId === 'harbour');
    assert.equal(me.repeat, 'next');
    assert.equal((await send({ type: 'setProfile', profileId: 'x' })).reason, 'unknown_profile');
  });
  await step('malformed command keeps the connection', async () => {
    assert.equal((await send({ type: 'explode' })).reason, 'bad_request');
    assert.equal((await state()).type, 'state');
  });
  simctl('io', udid, 'screenshot', process.env.SHOT ?? '/tmp/player-e2e.png');
  console.log('ALL PASS');
} finally {
  server.kill();
}
