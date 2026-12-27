const allowedDrift = { paused: 0.05, playing: 1.5 };

export const createMirror = (video) => {
    let currentId = null;

    const follow = (videoId, position, isPlaying) => {
        if (videoId !== currentId) {
            currentId = videoId;
            video.hidden = videoId === null;

            if (videoId === null) video.removeAttribute('src');
            else video.src = `/api/videos/${encodeURIComponent(videoId)}/preview`;

            video.load();
        }

        if (videoId === null) return;
        const drift = Math.abs(video.currentTime - position);
        if (drift > allowedDrift[isPlaying ? 'playing' : 'paused']) video.currentTime = position;

        if (isPlaying && video.paused) video.play().catch(() => {});
        if (!isPlaying && !video.paused) video.pause();
    };

    return { follow };
};
