import { api } from '../../core/api.js';
import { askInDialog, part, setText } from '../../core/dom.js';
import { selectedPhone } from '../../core/state.js';
import { createVideoRow } from './video-row.js';

const emptyText = (query) => (query ? `No videos match “${query}”.` : 'No videos yet. Add your first MP4 above.');

export const matching = (videos, query) => {
    const wanted = query.trim().toLocaleLowerCase();

    return wanted ? videos.filter(({ title }) => title.toLocaleLowerCase().includes(wanted)) : videos;
};

export const createLibrary = ({ onError, runCommand, store }) => {
    const root = document.getElementById('library');
    const list = root.querySelector('.library__list');
    const search = root.querySelector('#search');
    const renameDialog = document.getElementById('rename');
    const deleteDialog = document.getElementById('delete');
    const rows = new Map();

    const rename = async ({ id, title }) => {
        const input = renameDialog.querySelector('input');
        input.value = title;
        if (!await askInDialog(renameDialog) || input.value.trim() === title) return;

        await api.renameVideo(id, input.value).catch(onError);
    };

    const remove = async ({ id, title }) => {
        setText(part(deleteDialog, 'title'), title);
        if (!await askInDialog(deleteDialog)) return;

        try {
            await api.deleteVideo(id);
            root.querySelector('#library-title').focus();
        } catch (error) {
            onError(error);
        }
    };

    const actions = { delete: remove, play: ({ id }) => runCommand('load', { videoId: id }), rename };

    const removeMissingRows = (videos) => {
        const wanted = new Set(videos.map(({ id }) => id));

        rows.forEach((row, id) => {
            if (wanted.has(id)) return;

            row.remove();
            rows.delete(id);
        });
    };

    const render = ({ currentId, downloaded, hasPhone, videos }) => {
        const visible = matching(videos, search.value);
        const onPhone = new Set(downloaded);
        removeMissingRows(visible);

        visible.forEach((video, index) => {
            const row = rows.get(video.id) ?? createVideoRow(video, actions);
            rows.set(video.id, row);
            row.update(video, { hasPhone, isCurrent: video.id === currentId, isOnPhone: onPhone.has(video.id) });

            if (list.children[index] !== row.element) list.insertBefore(row.element, list.children[index] ?? null);
        });

        const empty = part(root, 'empty');
        empty.hidden = visible.length > 0;
        setText(empty, emptyText(search.value.trim()));
    };

    const select = (state) => {
        const phone = selectedPhone(state);

        return {
            currentId: phone?.state.videoId ?? null,
            downloaded: phone?.state.downloaded ?? [],
            hasPhone: phone !== null,
            videos: state.videos,
        };
    };

    search.addEventListener('input', () => render(select(store.get())));
    store.watch(select, render);
};
