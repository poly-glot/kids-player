import assert from 'node:assert/strict';
import { test } from 'node:test';
import { clock, fileSize, titleFromFilename } from '../../Public/core/format.js';
import { connectLive } from '../../Public/core/live.js';
import { estimatedPosition, phoneAddress, selectedPhone, videosAddedSince, videosMatching, videosMissingFrom } from '../../Public/core/state.js';
import { createStore } from '../../Public/core/store.js';
import { createUploadQueue } from '../../Public/features/uploads/upload-queue.js';
import { createYouTubeImport } from '../../Public/features/uploads/youtube.js';

const settle = () => new Promise((resolve) => setTimeout(resolve, 5));

test('clock formats minutes and hours', () => {
    assert.deepEqual([0, 65.9, 3725, NaN].map(clock), ['0:00', '1:05', '1:02:05', '0:00']);
});

test('fileSize picks a readable unit', () => {
    assert.deepEqual([500, 2_600_000, 148_000_000, 999_900, 3_200_000_000].map(fileSize), ['1 kB', '2.6 MB', '148 MB', '1.0 MB', '3.2 GB']);
});

test('titleFromFilename tidies the name', () => {
    assert.equal(titleFromFilename('reef_at-noon.final.mp4'), 'reef at noon.final');
    assert.equal(titleFromFilename('.mp4'), 'Untitled video');
    assert.doesNotThrow(() => encodeURIComponent(titleFromFilename(`${'a'.repeat(119)}🎬🎬.mp4`)));
});

test('phoneAddress prefers the address the panel was opened with', () => {
    const server = { addresses: ['10.0.0.2', '192.168.0.4'], port: 9330 };
    assert.equal(phoneAddress(server, new URL('http://192.168.0.9:8080')), '192.168.0.9, port 8080');
    assert.equal(phoneAddress(server, new URL('http://localhost:9330')), '10.0.0.2 or 192.168.0.4, port 9330');
    assert.equal(phoneAddress(server, new URL('http://127.0.0.1:9330')), '10.0.0.2 or 192.168.0.4, port 9330');
});

test('estimatedPosition moves only while playing and stops at the end', () => {
    assert.equal(estimatedPosition({ duration: 10, playing: true, position: 2 }, 1000, 4000), 5);
    assert.equal(estimatedPosition({ duration: 10, playing: true, position: 9 }, 0, 9000), 10);
    assert.equal(estimatedPosition({ duration: 10, playing: false, position: 2 }, 0, 9000), 2);
});

test('selectedPhone falls back to the first connected phone', () => {
    const phones = [{ id: 'a' }, { id: 'b' }];
    assert.equal(selectedPhone({ phones, selectedPhoneId: 'b' }).id, 'b');
    assert.equal(selectedPhone({ phones, selectedPhoneId: 'gone' }).id, 'a');
    assert.equal(selectedPhone({ phones: [], selectedPhoneId: 'a' }), null);
});

test('videosMatching ignores case and surrounding spaces', () => {
    const videos = [{ title: 'Reef at noon' }, { title: 'Night train' }];
    assert.deepEqual(videosMatching(videos, ' REEF ').map(({ title }) => title), ['Reef at noon']);
    assert.equal(videosMatching(videos, '  '), videos);
});

test('videosMissingFrom lists what the phone lacks', () => {
    const missing = videosMissingFrom({ state: { downloaded: ['a'] } }, [{ id: 'a' }, { id: 'b' }]);
    assert.deepEqual(missing.map(({ id }) => id), ['b']);
});

test('videosAddedSince lists only new videos', () => {
    const added = videosAddedSince([{ id: 'a' }], [{ id: 'a' }, { id: 'b' }]);
    assert.deepEqual(added.map(({ id }) => id), ['b']);
});

test('live updates poll while the socket is closed and stop once it opens', async (t) => {
    t.mock.timers.enable({ apis: ['setTimeout'] });
    const sockets = [];
    t.after(() => {
        delete globalThis.location;
        delete globalThis.WebSocket;
    });
    globalThis.location = { host: 'x.web.app', protocol: 'https:' };
    globalThis.WebSocket = class extends EventTarget {
        constructor() {
            super();
            sockets.push(this);
        }

        close() {}
    };

    const seen = [];
    const flush = () => new Promise(setImmediate);
    const answers = [async () => 'first', async () => 'second', async () => { throw new Error('Down'); }];
    const disconnect = connectLive({
        fetchSnapshot: () => answers.shift()(),
        onClosed: () => seen.push('closed'),
        onEvent: () => {},
        onOpen: () => seen.push('open'),
        onSnapshot: (snapshot) => seen.push(snapshot),
    });

    sockets[0].dispatchEvent(new Event('close'));
    await flush();
    t.mock.timers.tick(3000);
    await flush();
    assert.deepEqual(seen, ['first', 'second']);

    sockets.at(-1).dispatchEvent(new Event('open'));
    t.mock.timers.tick(3000);
    await flush();
    assert.deepEqual(seen, ['first', 'second', 'open']);

    sockets.at(-1).dispatchEvent(new Event('close'));
    t.mock.timers.tick(3000);
    await flush();
    assert.deepEqual(seen, ['first', 'second', 'open', 'closed', 'closed']);
    disconnect();
});

test('polled imports finish when a video appears or the wait runs out', async (t) => {
    let now = 0;
    t.mock.method(performance, 'now', () => now);
    t.mock.method(globalThis, 'fetch', async () => new Response(null, { status: 202 }));
    t.after(() => delete globalThis.document);

    const status = {};
    const input = {};
    const form = Object.assign(new EventTarget(), { querySelector: (selector) => (selector === 'input' ? input : status) });
    globalThis.document = { getElementById: () => ({ querySelector: () => form }) };

    const toasts = [];
    const youtube = createYouTubeImport({ onError: assert.fail, toast: (text) => toasts.push(text) });
    const submit = async () => {
        form.dispatchEvent(new Event('submit'));
        await settle();
    };

    youtube.reconcile([{ title: 'Uploaded' }]);
    assert.deepEqual(toasts, []);

    await submit();
    await submit();
    youtube.reconcile([{ title: 'Reef' }]);
    assert.deepEqual(toasts, ['“Reef” is on the server.']);
    assert.equal(status.hidden, false);

    now = 16 * 60 * 1000;
    youtube.reconcile([]);
    assert.match(toasts[1], /not added/);
    assert.equal(status.hidden, true);
});

test('store tells watchers only about changes they select', () => {
    const store = createStore({ a: 1, b: 1 });
    const seen = [];
    store.watch(({ a }) => a, (a) => seen.push(a));
    store.set({ b: 2 });
    store.set({ a: 2 });
    assert.deepEqual(seen, [1, 2]);
});

test('uploads run one at a time, and a failure does not stop the next', async () => {
    const running = [];
    let mostAtOnce = 0;
    const statuses = {};
    const queue = createUploadQueue({
        onChange: ({ id, status }) => { statuses[id] = status; },
        upload: async ({ title }) => {
            running.push(title);
            mostAtOnce = Math.max(mostAtOnce, running.length);
            await settle();
            running.pop();
            if (title === 'bad') throw new Error('Damaged');
        },
    });
    ['one', 'bad', 'two'].forEach((title) => queue.add({}, title));
    assert.equal(queue.isBusy(), true);
    await new Promise((resolve) => setTimeout(resolve, 60));
    assert.equal(mostAtOnce, 1);
    assert.deepEqual(statuses, { 1: 'done', 2: 'failed', 3: 'done' });
    assert.equal(queue.isBusy(), false);
});

test('removing an upload cancels it and starts the next', async () => {
    const statuses = {};
    const queue = createUploadQueue({
        onChange: ({ id, status }) => { statuses[id] = status; },
        upload: ({ title }, { signal }) => new Promise((resolve, reject) => {
            if (title === 'quick') return resolve();
            signal.addEventListener('abort', () => reject(new DOMException('Cancelled', 'AbortError')));
        }),
    });
    queue.add({}, 'slow');
    queue.add({}, 'quick');
    await settle();
    queue.remove(1);
    await settle();
    assert.deepEqual(statuses, { 1: 'removed', 2: 'done' });
});
