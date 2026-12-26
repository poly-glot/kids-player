export const createUploadQueue = ({ onChange, upload }) => {
    const items = new Map();
    let lastId = 0;
    let isRunning = false;

    const change = (id, changes) => {
        if (!items.has(id)) return;

        const item = { ...items.get(id), ...changes };
        items.set(id, item);
        onChange(item);
    };

    const run = async (item) => {
        const controller = new AbortController();
        change(item.id, { controller, progress: 0, status: 'uploading' });

        try {
            const onProgress = (progress) => change(item.id, { progress });
            await upload(item, { onProgress, signal: controller.signal });
            change(item.id, { progress: 1, status: 'done' });
            items.delete(item.id);
        } catch ({ message, name }) {
            if (name !== 'AbortError') change(item.id, { error: message, status: 'failed' });
        }
    };

    const start = async () => {
        if (isRunning) return;

        isRunning = true;
        let next = [...items.values()].find(({ status }) => status === 'waiting');

        while (next) {
            await run(next);
            next = [...items.values()].find(({ status }) => status === 'waiting');
        }

        isRunning = false;
    };

    const add = (file, title) => {
        lastId += 1;
        const item = { error: '', file, id: lastId, progress: 0, status: 'waiting', title };
        items.set(item.id, item);
        onChange(item);
        start();
    };

    const retry = (id) => {
        change(id, { error: '', status: 'waiting' });
        start();
    };

    const remove = (id) => {
        const item = items.get(id);
        if (!item) return;

        items.delete(id);
        item.controller?.abort();
        onChange({ ...item, status: 'removed' });
    };

    const isBusy = () => [...items.values()].some(({ status }) => status === 'uploading' || status === 'waiting');

    return { add, isBusy, remove, retry };
};
