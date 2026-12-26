import { clone, part, setText } from '../../core/dom.js';

const statusText = ({ error, progress, status }) => {
    if (status === 'waiting') return 'Waiting';
    if (status === 'failed') return error;
    if (progress >= 1) return 'Checking the video';

    return `${Math.floor(progress * 100)}% uploaded`;
};

export const createUploadRow = ({ id, title }, { onRemove, onRetry }) => {
    const element = clone('upload-row');
    const progress = part(element, 'progress');
    const retry = element.querySelector('[data-action="retry"]');
    const remove = element.querySelector('[data-action="remove"]');

    setText(part(element, 'title'), title);
    progress.setAttribute('aria-label', `Uploading ${title}`);
    retry.setAttribute('aria-label', `Try again ${title}`);
    retry.addEventListener('click', () => onRetry(id));
    remove.addEventListener('click', () => onRemove(id));

    const update = (item) => {
        const hasFailed = item.status === 'failed';
        const removeLabel = hasFailed ? 'Remove' : 'Cancel';
        if (!hasFailed && document.activeElement === retry) remove.focus();

        element.dataset.status = item.status;
        setText(part(element, 'status'), statusText(item));
        progress.hidden = hasFailed;
        progress.value = item.progress;
        retry.hidden = !hasFailed;
        setText(remove, removeLabel);
        remove.setAttribute('aria-label', `${removeLabel} ${title}`);
    };

    return { element, update };
};
