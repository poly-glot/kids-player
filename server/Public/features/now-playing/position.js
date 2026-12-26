import { part, setText } from '../../core/dom.js';
import { clock } from '../../core/format.js';
import { estimatedPosition, selectedPhone } from '../../core/state.js';
import { createMirror } from './mirror.js';

const refreshInterval = 250;

export const createPosition = ({ root, runCommand, store }) => {
    const seek = part(root, 'seek');
    const mirror = createMirror(part(root, 'mirror'));
    let isSeeking = false;
    let isSending = false;

    const playerState = () => selectedPhone(store.get())?.state ?? null;

    const current = () => estimatedPosition(playerState(), store.get().statesReceivedAt, performance.now());

    const seekTo = (position) => runCommand('seek', { position: Math.max(0, position) });

    const show = (position) => {
        const { duration } = playerState();

        setText(part(root, 'elapsed'), clock(position));
        seek.setAttribute('aria-valuetext', `${clock(position)} of ${clock(duration)}`);
    };

    const refresh = () => {
        const state = playerState();
        if (document.hidden) return;
        if (!state) return mirror.follow(null, 0, false);

        const position = current();
        mirror.follow(state.videoId ?? null, position, state.playing);
        if (isSeeking) return;

        seek.value = position;
        show(position);
    };

    const setDuration = (duration, hasVideo) => {
        seek.disabled = !hasVideo;
        seek.max = Math.max(duration, 1);
        setText(part(root, 'total'), clock(duration));
        refresh();
    };

    seek.addEventListener('input', () => {
        isSeeking = true;
        if (playerState()) show(Number(seek.value));
    });
    seek.addEventListener('change', async () => {
        isSending = true;
        await seekTo(Number(seek.value));
        isSending = false;
        isSeeking = false;
    });
    ['blur', 'pointercancel', 'pointerup'].forEach((name) => seek.addEventListener(name, () => setTimeout(() => {
        isSeeking = isSending;
    })));
    setInterval(refresh, refreshInterval);

    return { setDuration, skip: (seconds) => seekTo(current() + seconds) };
};
