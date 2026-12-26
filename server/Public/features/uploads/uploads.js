import { uploadVideo } from '../../core/api.js';
import { part } from '../../core/dom.js';
import { titleFromFilename } from '../../core/format.js';
import { createUploadQueue } from './upload-queue.js';
import { createUploadRow } from './upload-row.js';

const isMP4 = ({ name, type }) => type === 'video/mp4' || name.toLowerCase().endsWith('.mp4');

export const createUploads = ({ onError, toast }) => {
    const root = document.getElementById('uploads');
    const drop = part(root, 'drop');
    const list = part(root, 'list');
    const input = root.querySelector('input');
    const rows = new Map();

    const addRow = (item) => {
        const row = createUploadRow(item, { onRemove: queue.remove, onRetry: queue.retry });
        list.append(row.element);
        rows.set(item.id, row);

        return row;
    };

    const removeRow = (id) => {
        const row = rows.get(id);
        if (!row) return;

        if (row.element.contains(document.activeElement)) input.focus();
        row.element.remove();
        rows.delete(id);
    };

    const render = (item) => {
        if (item.status === 'removed') return removeRow(item.id);

        if (item.status === 'done') {
            removeRow(item.id);
            return toast(`“${item.title}” is on the server.`);
        }

        const row = rows.get(item.id) ?? addRow(item);
        row.update(item);

        if (item.status === 'failed') toast(`“${item.title}” was not added. ${item.error}`);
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
