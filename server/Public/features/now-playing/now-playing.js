import { part, setOptions, setText } from '../../core/dom.js';
import { count } from '../../core/format.js';
import { phoneAddress, selectedPhone, videosMissingFrom } from '../../core/state.js';
import { createPosition } from './position.js';

const icons = { pause: 'M6 4h4v16H6zM14 4h4v16h-4z', play: 'M7 4l13 8-13 8z' };

const syncLabel = (missing) => (missing === 0 ? 'Sync videos' : `Send ${count(missing, 'new video')} to phone`);

const profileOptions = (profiles) => profiles.map(({ id, name }) => ({ label: name, value: id }));

const titleOf = (videoId, videos) => {
    if (!videoId) return 'Nothing is playing';

    return videos.find(({ id }) => id === videoId)?.title ?? 'A video that is only on the phone';
};

const select = (state) => {
    const phone = selectedPhone(state);
    if (!phone) return { missing: 0, player: null, title: '' };

    const { downloaded, position, ...player } = phone.state;

    const missing = videosMissingFrom(phone, state.videos).length;
    const title = titleOf(player.videoId, state.videos);

    return { missing, player, title };
};

export const createNowPlaying = ({ runCommand, store }) => {
    const root = document.getElementById('now-playing');
    const toggle = part(root, 'toggle');
    const profile = root.querySelector('#profile');
    const repeat = root.querySelector('#repeat');
    const position = createPosition({ root, runCommand, store });

    const renderTransport = ({ playing, videoId }) => {
        toggle.disabled = !videoId;
        toggle.setAttribute('aria-label', playing ? 'Pause' : 'Play');
        part(root, 'toggle-icon').setAttribute('d', playing ? icons.pause : icons.play);
        root.querySelectorAll('[data-skip]').forEach((button) => {
            button.disabled = !videoId;
        });
    };

    const render = ({ missing, player, title }) => {
        part(root, 'guide').hidden = player !== null;
        part(root, 'deck').hidden = player === null;
        if (!player) return;

        setText(part(root, 'title'), title);
        setText(part(root, 'screen-message'), player.videoId ? '' : 'Pick a video below to play it on the phone.');
        setText(part(root, 'sync'), syncLabel(missing));
        setOptions(profile, profileOptions(player.profiles), player.profileId);
        repeat.value = player.repeat;
        renderTransport(player);
        position.setDuration(player.duration, Boolean(player.videoId));
    };

    const change = async (type, values) => {
        const isChanged = await runCommand(type, values);
        if (!isChanged) render(select(store.get()));
    };

    part(root, 'transport').addEventListener('click', ({ target }) => {
        const button = target.closest('button');
        if (!button) return;

        const { command, skip } = button.dataset;
        if (command) return runCommand(command);
        if (skip) return position.skip(Number(skip));

        runCommand(selectedPhone(store.get()).state.playing ? 'pause' : 'play');
    });
    profile.addEventListener('change', () => change('setProfile', { profileId: profile.value }));
    repeat.addEventListener('change', () => change('setRepeat', { mode: repeat.value }));
    part(root, 'sync').addEventListener('click', () => runCommand('sync'));

    store.watch(
        ({ server }) => server,
        (server) => setText(part(root, 'addresses'), phoneAddress(server, location)),
    );
    store.watch(select, render);
};
