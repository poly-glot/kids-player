class ApiError extends Error {
    constructor(message, status) {
        super(message);
        this.name = 'ApiError';
        this.status = status;
    }
}

const unreachable = () => new ApiError('The server cannot be reached.', 0);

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
    const content = await response.json().catch(() => null);
    if (!response.ok) throw failure(response.status, content);

    return content;
};

const segment = encodeURIComponent;

export const api = {
    deleteVideo: (id) => request('DELETE', `/videos/${segment(id)}`),
    phones: () => request('GET', '/phones'),
    renameVideo: (id, title) => request('PATCH', `/videos/${segment(id)}`, { title }),
    runCommand: (phoneId, command) => request('POST', `/phones/${segment(phoneId)}/commands`, command),
    server: () => request('GET', '/server'),
    session: () => request('GET', '/session'),
    signIn: (password) => request('POST', '/session', { password }),
    signOut: () => request('DELETE', '/session'),
    videos: () => request('GET', '/videos'),
};

const sendFile = (url, file, { onProgress, signal }) => new Promise((resolve, reject) => {
    const upload = new XMLHttpRequest();

    upload.open('PUT', url);
    upload.responseType = 'json';
    upload.setRequestHeader('Content-Type', 'video/mp4');
    upload.upload.addEventListener('progress', ({ loaded, total }) => onProgress(total > 0 ? loaded / total : 0));
    upload.addEventListener('error', () => reject(unreachable()));
    upload.addEventListener('abort', () => reject(new DOMException('Cancelled', 'AbortError')));
    upload.addEventListener('load', () => {
        if (upload.status >= 200 && upload.status < 300) resolve();
        else reject(failure(upload.status, upload.response));
    });
    signal.addEventListener('abort', () => upload.abort(), { once: true });
    upload.send(file);
});

export const uploadVideo = async (file, title, options) => {
    const { id, url } = await request('POST', '/uploads', { size: file.size });
    options.signal.throwIfAborted();
    await sendFile(url, file, options);

    return request('POST', '/videos', { title, upload: id });
};
