export const initialState = {
    isLive: false,
    phones: [],
    selectedPhoneId: null,
    server: { addresses: [], name: '', port: 9330 },
    statesReceivedAt: 0,
    videos: [],
};

export const selectedPhone = ({ phones, selectedPhoneId }) =>
    phones.find(({ id }) => id === selectedPhoneId) ?? phones[0] ?? null;

const isLocalAddress = (hostname) => !hostname.startsWith('127.') && /^(\d+(\.\d+){3}|.+\.local)$/.test(hostname);

export const phoneAddress = ({ addresses, port }, page) => {
    if (page.protocol === 'http:' && isLocalAddress(page.hostname)) return `${page.hostname}, port ${page.port || 80}`;

    return `${addresses.join(' or ') || 'this computer’s address'}, port ${port}`;
};

export const estimatedPosition = ({ duration, playing, position }, receivedAt, now) => {
    if (!playing) return position;

    return Math.min(position + (now - receivedAt) / 1000, duration);
};

export const videosMatching = (videos, query) => {
    const wanted = query.trim().toLocaleLowerCase();
    if (!wanted) return videos;

    return videos.filter(({ title }) => title.toLocaleLowerCase().includes(wanted));
};

const videosExcept = (ids, videos) => {
    const excluded = new Set(ids);

    return videos.filter(({ id }) => !excluded.has(id));
};

export const videosMissingFrom = (phone, videos) => videosExcept(phone.state.downloaded, videos);

export const videosAddedSince = (previous, videos) => videosExcept(previous.map(({ id }) => id), videos);
