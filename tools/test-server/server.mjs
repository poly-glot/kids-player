import { createReadStream } from 'node:fs';
import { readFile, readdir, stat } from 'node:fs/promises';
import { createServer } from 'node:http';
import { hostname } from 'node:os';
import { dirname, extname, basename, join } from 'node:path';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';
import { parseArgs, promisify } from 'node:util';
import { execFile } from 'node:child_process';
import { WebSocket, WebSocketServer } from 'ws';

const execFileAsync = promisify(execFile);
const here = dirname(fileURLToPath(import.meta.url));
const REPLY_TIMEOUT_MS = 5000;
const LOOPBACK_ADDRESSES = new Set(['127.0.0.1', '::1', '::ffff:127.0.0.1']);
const MAX_BODY_BYTES = 64 * 1024;

const { values: options } = parseArgs({
  options: {
    port: { type: 'string', default: '9330' },
    name: { type: 'string', default: hostname() },
    media: { type: 'string', default: join(here, 'media') },
    titles: { type: 'string', default: join(here, 'titles.json') },
  },
});

const port = Number(options.port);
const serverName = options.name;

async function probeDuration(file) {
    const { stdout } = await execFileAsync('ffprobe', [
        '-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', file,
    ]);
    return Number(stdout.trim());
}

async function loadTitles() {
    try {
        return JSON.parse(await readFile(options.titles, 'utf8'));
    } catch {
        return {};
    }
}

async function scanLibrary() {
    const titles = await loadTitles();
    const files = (await readdir(options.media)).filter((name) => extname(name) === '.mp4');
    const entries = await Promise.all(files.map(async (name) => {
        const id = basename(name, '.mp4');
        const path = join(options.media, name);
        const info = await stat(path);
        return {
            id,
            title: titles[id] ?? id,
            duration: await probeDuration(path),
            size: info.size,
            url: `/media/${encodeURIComponent(name)}`,
            path,
            file: name,
        };
    }));
    return entries.sort((a, b) => a.id.localeCompare(b.id));
}

const library = await scanLibrary().catch((error) => {
    console.error(`media scan failed: ${error.message}`);
    return [];
});
const videosByFile = new Map(library.map((video) => [video.file, video]));

function publicVideos() {
    return library.map(({ id, title, duration, size, url }) => ({ id, title, duration, size, url }));
}

function safeDecode(text) {
    try {
        return decodeURIComponent(text);
    } catch {
        return null;
    }
}

function sendJson(response, status, body) {
    response.writeHead(status, { 'Content-Type': 'application/json' });
    response.end(JSON.stringify(body));
}

function parseRange(header, size) {
    const match = /^bytes=(\d*)-(\d*)$/.exec(header ?? '');
    if (!match || (match[1] === '' && match[2] === '')) {
        return null;
    }
    if (match[1] === '') {
        const suffixLength = Math.min(Number(match[2]), size);
        return { start: size - suffixLength, end: size - 1 };
    }
    const start = Number(match[1]);
    const end = match[2] === '' ? size - 1 : Math.min(Number(match[2]), size - 1);
    return { start, end };
}

function serveMedia(request, response, video) {
    const { size } = video;
    const range = parseRange(request.headers.range, size);
    const headers = { 'Accept-Ranges': 'bytes', 'Content-Type': 'video/mp4' };

    if (!range) {
        response.writeHead(200, { ...headers, 'Content-Length': size });
        createReadStream(video.path).pipe(response);
        return;
    }
    if (range.start > range.end || range.start >= size) {
        response.writeHead(416, { 'Content-Range': `bytes */${size}` });
        response.end();
        return;
    }
    response.writeHead(206, {
        ...headers,
        'Content-Length': range.end - range.start + 1,
        'Content-Range': `bytes ${range.start}-${range.end}/${size}`,
    });
    createReadStream(video.path, { start: range.start, end: range.end }).pipe(response);
}

function readJsonBody(request) {
    return new Promise((resolve, reject) => {
        const chunks = [];
        let received = 0;
        request.on('data', (chunk) => {
            received += chunk.length;
            if (received > MAX_BODY_BYTES) {
                reject(new Error('body too large'));
                request.destroy();
                return;
            }
            chunks.push(chunk);
        });
        request.on('end', () => {
            try {
                resolve(JSON.parse(Buffer.concat(chunks).toString('utf8')));
            } catch {
                reject(new Error('body is not JSON'));
            }
        });
        request.on('error', reject);
    });
}

const phoneSockets = () => [...wss.clients].filter((socket) => socket.readyState === WebSocket.OPEN);

let nextCommandId = 1;
const pendingReplies = new Map();

function withCommandId(command) {
    return command.id === undefined ? { ...command, id: nextCommandId++ } : command;
}

function broadcast(command) {
    const text = JSON.stringify(command);
    const phones = phoneSockets();
    for (const phone of phones) {
        phone.send(text);
    }
    console.log(`-> ${phones.length} phone(s) ${text}`);
}

function awaitReply(id) {
    return new Promise((resolve, reject) => {
        const timer = setTimeout(() => {
            pendingReplies.delete(id);
            reject(new Error('timeout'));
        }, REPLY_TIMEOUT_MS);
        pendingReplies.set(id, (reply) => {
            clearTimeout(timer);
            pendingReplies.delete(id);
            resolve(reply);
        });
    });
}

async function handleCommandPost(request, response) {
    if (!LOOPBACK_ADDRESSES.has(request.socket.remoteAddress)) {
        return sendJson(response, 403, { error: 'loopback only' });
    }
    if (request.headers.origin) {
        return sendJson(response, 403, { error: 'not for web pages' });
    }
    let command;
    try {
        command = await readJsonBody(request);
    } catch (error) {
        return sendJson(response, 400, { error: error.message });
    }
    if (typeof command?.type !== 'string') {
        return sendJson(response, 400, { error: 'command needs a string type' });
    }
    if (phoneSockets().length === 0) {
        return sendJson(response, 503, { error: 'no phone connected' });
    }
    const withId = withCommandId(command);
    const reply = awaitReply(withId.id);
    broadcast(withId);
    try {
        sendJson(response, 200, await reply);
    } catch {
        sendJson(response, 504, { error: 'no reply within 5 seconds' });
    }
}

function handleHttp(request, response) {
    const url = URL.parse(request.url, 'http://localhost');
    if (!url) return sendJson(response, 400, { error: 'bad request' });

    const { pathname } = url;

    if (request.method === 'GET' && pathname === '/info') {
        return sendJson(response, 200, { app: 'player-server', name: serverName });
    }
    if (request.method === 'GET' && pathname === '/videos') {
        return sendJson(response, 200, publicVideos());
    }
    if (request.method === 'GET' && pathname.startsWith('/media/')) {
        const video = videosByFile.get(safeDecode(pathname.slice('/media/'.length)));
        return video ? serveMedia(request, response, video) : sendJson(response, 404, { error: 'not found' });
    }
    if (request.method === 'POST' && pathname === '/command') {
        return handleCommandPost(request, response);
    }
    sendJson(response, 404, { error: 'not found' });
}

function handlePhoneMessage(text) {
    console.log(`<- ${text}`);
    let message;
    try {
        message = JSON.parse(text);
    } catch {
        return;
    }
    pendingReplies.get(message?.id)?.(message);
}

function parseNumber(text, usage) {
    const value = Number(text);
    if (Number.isNaN(value)) {
        throw new Error(usage);
    }
    return value;
}

function commandFromLine(line) {
    const [verb, ...args] = line.trim().split(/\s+/);
    switch (verb) {
        case 'load':
            return {
                type: 'load',
                videoId: args[0],
                ...(args[1] !== undefined && { position: parseNumber(args[1], 'usage: load <videoId> [position]') }),
            };
        case 'seek':
            return { type: 'seek', position: parseNumber(args[0], 'usage: seek <seconds>') };
        case 'play':
        case 'pause':
        case 'next':
        case 'previous':
        case 'sync':
            return { type: verb };
        case 'state':
            return { type: 'getState' };
        case 'profile':
            return { type: 'setProfile', profileId: args[0] };
        case 'repeat':
            return { type: 'setRepeat', mode: args[0] };
        case 'raw':
            return JSON.parse(args.join(' '));
        default:
            throw new Error(`unknown command "${verb}", type help`);
    }
}

const helpText = [
    'commands:',
    '  load <videoId> [position]   play a video from the list',
    '  seek <seconds>              jump to a position',
    '  play | pause                resume or pause',
    '  next | previous             change video',
    '  profile <profileId>         switch profile',
    '  repeat one|next            set repeat mode',
    '  state                       ask the phone for its state',
    '  sync                        ask the phone to refresh its list',
    '  raw <json>                  send any JSON message',
    '  help                        show this list',
].join('\n');

const server = createServer(handleHttp);
const wss = new WebSocketServer({ server, path: '/remote' });

wss.on('connection', (socket, request) => {
    console.log(`phone connected from ${request.socket.remoteAddress}`);
    socket.on('message', (data) => handlePhoneMessage(data.toString()));
    socket.on('close', () => console.log('phone disconnected'));
});

createInterface({ input: process.stdin }).on('line', (line) => {
    if (line.trim() === '') {
        return;
    }
    if (line.trim() === 'help') {
        console.log(helpText);
        return;
    }
    try {
        broadcast(withCommandId(commandFromLine(line)));
    } catch (error) {
        console.error(error.message);
    }
});

server.listen(port, '0.0.0.0', () => {
    console.log(`player-server "${serverName}" listening on 0.0.0.0:${port}`);
    console.log(`${library.length} video(s) in ${options.media}`);
    for (const video of library) {
        console.log(`  ${video.id}  ${video.title}  ${video.duration.toFixed(1)}s  ${video.size} bytes`);
    }
});
