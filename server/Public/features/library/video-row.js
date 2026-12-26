import { clone, part, setText } from '../../core/dom.js';
import { clock, fileSize } from '../../core/format.js';

const thumbnailLoader = new IntersectionObserver((entries) => {
    entries.filter(({ isIntersecting }) => isIntersecting).forEach(({ target }) => {
        target.src = target.dataset.source;
        thumbnailLoader.unobserve(target);
    });
}, { rootMargin: '200px' });

const phoneStatus = ({ hasPhone, isCurrent, isOnPhone }) => {
    if (!hasPhone) return '';
    if (isCurrent) return ', on the phone now';

    return isOnPhone ? ', saved on the phone' : ', not on the phone';
};

export const createVideoRow = (video, actions) => {
    const element = clone('video-row');
    const thumbnail = element.querySelector('video');
    let current = video;

    if (video.thumbnail) {
        thumbnail.poster = `/media/${encodeURIComponent(video.thumbnail)}`;
    } else {
        thumbnail.dataset.source = `/media/${encodeURIComponent(video.id)}.mp4#t=1`;
        thumbnailLoader.observe(thumbnail);
    }

    element.addEventListener('click', ({ target }) => {
        const action = target.closest('[data-action]')?.dataset.action;
        if (action) actions[action](current);
    });

    const update = (changed, status) => {
        current = changed;
        element.dataset.current = String(status.isCurrent);
        setText(part(element, 'title'), changed.title);
        setText(part(element, 'duration'), clock(changed.duration));
        setText(part(element, 'detail'), `${fileSize(changed.size)}${phoneStatus(status)}`);

        element.querySelectorAll('[data-action]').forEach((button) => {
            button.setAttribute('aria-label', `${button.textContent} ${changed.title}`);
        });
        element.querySelector('[data-action="play"]').disabled = !status.hasPhone;
    };

    const remove = () => {
        thumbnailLoader.unobserve(thumbnail);
        thumbnail.removeAttribute('src');
        thumbnail.load();
        element.remove();
    };

    return { element, remove, update };
};
