import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { mkdtempSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { createServer as createNetServer } from 'node:net';
import { get as httpGet } from 'node:http';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { createInterface } from 'node:readline';
import { after, before, describe, it } from 'node:test';
import { once } from 'node:events';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const mediaDir = mkdtempSync(join(tmpdir(), 'player-media-'));
const clipPath = join(mediaDir, 'clip.mp4');
const clipSize = () => statSync(clipPath).size;

async function freePort() {
    const probe = createNetServer();
    probe.listen(0, '127.0.0.1');
    await once(probe, 'listening');
    const { port } = probe.address();
    probe.close();
    await once(probe, 'close');
    return port;
}

describe('player test server', () => {
    let child;
    let base;
    let port;

    before(async () => {
        execFileSync('ffmpeg', [
            '-v', 'error', '-y',
            '-f', 'lavfi', '-i', 'testsrc=size=320x240:rate=10:duration=1',
            '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-movflags', '+faststart',
            clipPath,
        ]);
        writeFileSync(join(mediaDir, 'notes.txt'), 'not a video');

        port = await freePort();
        base = `http://127.0.0.1:${port}`;
        child = spawn(process.execPath, [
            join(here, 'server.mjs'),
            '--port', String(port),
            '--name', 'Test Mac',
            '--media', mediaDir,
        ], { stdio: ['pipe', 'pipe', 'inherit'] });

        const lines = createInterface({ input: child.stdout });
        for await (const line of lines) {
            if (line.includes('listening on')) {
                break;
            }
        }
        lines.close();
    });

    after(() => {
        child?.kill();
        rmSync(mediaDir, { recursive: true, force: true });
    });

    it('answers /info', async () => {
        const response = await fetch(`${base}/info`);

        assert.equal(response.status, 200);
        assert.deepEqual(await response.json(), { app: 'player-server', name: 'Test Mac' });
    });

    it('lists only mp4 files with sizes that match the files', async () => {
        const response = await fetch(`${base}/videos`);
        const videos = await response.json();

        assert.equal(response.status, 200);
        assert.equal(videos.length, 1);
        assert.deepEqual(videos[0], {
            id: 'clip',
            title: 'clip',
            duration: videos[0].duration,
            size: clipSize(),
            url: '/media/clip.mp4',
        });
        assert.ok(Math.abs(videos[0].duration - 1) < 0.2);
    });

    it('serves a byte range of a video', async () => {
        const response = await fetch(`${base}/media/clip.mp4`, { headers: { Range: 'bytes=0-99' } });
        const body = Buffer.from(await response.arrayBuffer());

        assert.equal(response.status, 206);
        assert.equal(response.headers.get('content-type'), 'video/mp4');
        assert.equal(response.headers.get('content-length'), '100');
        assert.equal(response.headers.get('content-range'), `bytes 0-99/${clipSize()}`);
        assert.equal(body.length, 100);
    });

    it('answers 404 for traversal and unknown files', async () => {
        const traversal = await rawGet(port, '/media/%2e%2e%2fpackage.json');
        const unknown = await fetch(`${base}/media/missing.mp4`);
        const notVideo = await fetch(`${base}/media/notes.txt`);

        assert.equal(traversal, 404);
        assert.equal(unknown.status, 404);
        assert.equal(notVideo.status, 404);
    });

    it('relays a /command through a connected phone', async () => {
        const noPhone = await fetch(`${base}/command`, {
            method: 'POST',
            body: JSON.stringify({ type: 'sync' }),
        });
        assert.equal(noPhone.status, 503);

        const phone = new WebSocket(`ws://127.0.0.1:${port}/remote`);
        await once(phone, 'open');
        phone.addEventListener('message', (event) => {
            const message = JSON.parse(event.data);
            phone.send(JSON.stringify({ type: 'ok', id: message.id }));
        });

        const response = await fetch(`${base}/command`, {
            method: 'POST',
            body: JSON.stringify({ type: 'sync' }),
        });
        const reply = await response.json();

        assert.equal(response.status, 200);
        assert.equal(reply.type, 'ok');
        assert.equal(Number.isInteger(reply.id), true);
        phone.close();
    });
});

function rawGet(port, path) {
    return new Promise((resolve, reject) => {
        httpGet({ host: '127.0.0.1', port, path }, (response) => {
            response.resume();
            resolve(response.statusCode);
        }).on('error', reject);
    });
}
