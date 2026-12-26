import { api } from '../../core/api.js';
import { part, setText } from '../../core/dom.js';

const importingText = (count) => (count === 1 ? 'Importing 1 video from YouTube' : `Importing ${count} videos from YouTube`);

export const createYouTubeImport = ({ onError, toast }) => {
    const form = part(document.getElementById('uploads'), 'youtube');
    const input = form.querySelector('input');
    const status = part(form, 'importing');
    let pending = 0;

    const render = () => {
        status.hidden = pending === 0;
        setText(status, importingText(pending));
    };

    const finished = ({ reason, title }) => {
        pending = Math.max(pending - 1, 0);
        render();
        toast(reason ? `The YouTube video was not added. ${reason}` : `“${title}” is on the server.`);
    };

    form.addEventListener('submit', async (event) => {
        event.preventDefault();

        try {
            await api.importFromYouTube(input.value);
            pending += 1;
            input.value = '';
            render();
        } catch (error) {
            onError(error);
        }
    });

    return { finished };
};
