import { api } from '../../core/api.js';
import { part, setText } from '../../core/dom.js';

const longestWait = 15 * 60 * 1000;

const importingText = (count) => (count === 1 ? 'Importing 1 video from YouTube' : `Importing ${count} videos from YouTube`);

export const createYouTubeImport = ({ onError, toast }) => {
    const form = part(document.getElementById('uploads'), 'youtube');
    const input = form.querySelector('input');
    const status = part(form, 'importing');
    const startTimes = [];

    const render = () => {
        status.hidden = startTimes.length === 0;
        setText(status, importingText(startTimes.length));
    };

    const finished = ({ reason, title }) => {
        startTimes.shift();
        render();
        toast(reason ? `The YouTube video was not added. ${reason}` : `“${title}” is on the server.`);
    };

    const reconcile = (addedVideos) => {
        addedVideos.slice(0, startTimes.length).forEach(finished);

        const isOverdue = performance.now() - startTimes[0] > longestWait;
        if (isOverdue) finished({ reason: 'It did not arrive within 15 minutes.' });
    };

    form.addEventListener('submit', async (event) => {
        event.preventDefault();

        try {
            await api.importFromYouTube(input.value);
            startTimes.push(performance.now());
            input.value = '';
            render();
        } catch (error) {
            onError(error);
        }
    });

    return { finished, reconcile };
};
