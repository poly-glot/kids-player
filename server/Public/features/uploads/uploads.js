import { uploadVideo } from '../../core/api.js';
import { clone, part, setText } from '../../core/dom.js';
import { titleFromFilename } from '../../core/format.js';
import { createUploadQueue } from './upload-queue.js';

const statusText = ({ error, progress, status }) => {
    if (status === 'waiting') return 'Waiting';
    if (status === 'failed') return error;
    if (progress >= 1) return 'Checking the video';

    return `${Math.floor(progress * 100)}% uploaded`;
};

const isMP4 = ({ name, type }) => type === 'video/mp4' || name.toLowerCase().endsWith('.mp4');

export const createUploads = ({ onError, toast }) => {
    const root = document.getElementById('uploads');
    const drop = part(root, 'drop');
    const list = part(root, 'list');
    const input = root.querySelector('input');
    const rows = new Map();

    const createRow = ({ id, title }) => {
        const row = clone('upload-row');
        setText(part(row, 'title'), title);
        row.querySelector('[data-action="retry"]').addEventListener('click', () => queue.retry(id));
        row.querySelector('[data-action="remove"]').addEventListener('click', () => queue.remove(id));
        part(row, 'progress').setAttribute('aria-label', `Uploading ${title}`);
        list.append(row);
        rows.set(id, row);

        return row;
    };

    const removeRow = (id) => {
        rows.get(id)?.remove();
        rows.delete(id);
    };

    const render = (item) => {
        if (item.status === 'removed') return removeRow(item.id);

        if (item.status === 'done') {
            removeRow(item.id);
            return toast(`“${item.title}” is on the server.`);
        }

        const row = rows.get(item.id) ?? createRow(item);
        const hasFailed = item.status === 'failed';
        row.dataset.status = item.status;
        setText(part(row, 'status'), statusText(item));
        part(row, 'progress').value = item.progress;
        part(row, 'progress').hidden = hasFailed;
        row.querySelector('[data-action="retry"]').hidden = !hasFailed;
        setText(row.querySelector('[data-action="remove"]'), hasFailed ? 'Remove' : 'Cancel');
        row.querySelectorAll('button').forEach((button) => {
            button.setAttribute('aria-label', `${button.textContent} ${item.title}`);
        });

        if (hasFailed) toast(`“${item.title}” was not added. ${item.error}`);
    };

    const queue = createUploadQueue({
        onChange: render,
        upload: async ({ file, title }, options) => {
            try {
                await uploadVideo(file, title, options);
            } catch (error) {
                if (error.status === 401) onError(error);
                throw error;
            }
        },
    });

    const addFiles = (files) => {
        const videos = [...files].filter(isMP4);
        if (videos.length < files.length) toast('Only MP4 files can be added.');

        videos.forEach((file) => queue.add(file, titleFromFilename(file.name)));
    };

    input.addEventListener('change', () => {
        addFiles(input.files);
        input.value = '';
    });

    addEventListener('dragover', (event) => {
        event.preventDefault();
        drop.dataset.over = 'true';
    });
    addEventListener('dragleave', ({ relatedTarget }) => {
        if (relatedTarget === null) drop.dataset.over = 'false';
    });
    addEventListener('drop', (event) => {
        event.preventDefault();
        drop.dataset.over = 'false';
        if (!root.closest('[hidden]')) addFiles(event.dataTransfer.files);
    });
    addEventListener('beforeunload', (event) => {
        if (queue.isBusy()) event.preventDefault();
    });
};
