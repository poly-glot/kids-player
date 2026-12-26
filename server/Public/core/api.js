export class ApiError extends Error {
    constructor(message, status) {
        super(message);
        this.name = 'ApiError';
        this.status = status;
    }
}

const unreachable = () => new ApiError('The server cannot be reached.', 0);

const parse = (text) => {
    try {
        return JSON.parse(text);
    } catch {
        return null;
    }
};

const failure = (status, body) => new ApiError(body?.reason ?? 'Something went wrong on the server.', status);

const request = async (method, path, body) => {
    const options = { method };

    if (body !== undefined) {
        options.body = JSON.stringify(body);
        options.headers = { 'Content-Type': 'application/json' };
    }

    const response = await fetch(`/api${path}`, options).catch(() => {
        throw unreachable();
    });
    const content = parse(await response.text());
    if (!response.ok) throw failure(response.status, content);

    return content;
};

const segment = encodeURIComponent;

export const api = {
    deleteVideo: (id) => request('DELETE', `/videos/${segment(id)}`),
    renameVideo: (id, title) => request('PATCH', `/videos/${segment(id)}`, { title }),
    runCommand: (phoneId, command) => request('POST', `/phones/${segment(phoneId)}/commands`, command),
    server: () => request('GET', '/server'),
    session: () => request('GET', '/session'),
    signIn: (password) => request('POST', '/session', { password }),
    signOut: () => request('DELETE', '/session'),
};

export const uploadVideo = (file, title, { onProgress, signal }) => new Promise((resolve, reject) => {
    const upload = new XMLHttpRequest();

    upload.open('POST', `/api/videos?title=${segment(title)}`);
    upload.setRequestHeader('Content-Type', 'video/mp4');
    upload.upload.addEventListener('progress', ({ loaded, total }) => onProgress(total > 0 ? loaded / total : 0));
    upload.addEventListener('error', () => reject(unreachable()));
    upload.addEventListener('abort', () => reject(new DOMException('Cancelled', 'AbortError')));
    upload.addEventListener('load', () => {
        const content = parse(upload.responseText);

        if (upload.status === 201) resolve(content);
        else reject(failure(upload.status, content));
    });
    signal.addEventListener('abort', () => upload.abort(), { once: true });
    upload.send(file);
});
