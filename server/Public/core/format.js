export const clock = (seconds) => {
    const whole = Math.max(0, Math.floor(seconds || 0));
    const hours = Math.floor(whole / 3600);
    const minutes = Math.floor((whole % 3600) / 60);
    const rest = String(whole % 60).padStart(2, '0');

    return hours > 0 ? `${hours}:${String(minutes).padStart(2, '0')}:${rest}` : `${minutes}:${rest}`;
};

const fileSizeUnits = ['kB', 'MB', 'GB', 'TB'];

export const fileSize = (bytes) => {
    let value = bytes / 1000;
    let unit = 0;

    while (value >= 999.5 && unit < fileSizeUnits.length - 1) {
        value /= 1000;
        unit += 1;
    }

    return `${value.toFixed(value < 10 && unit > 0 ? 1 : 0)} ${fileSizeUnits[unit]}`;
};

const maximumTitleLength = 120;

const tidied = (filename) =>
    filename.replace(/\.[^.]+$/, '').replace(/[_-]+/g, ' ').trim() || 'Untitled video';

export const titleFromFilename = (filename) => [...tidied(filename)].slice(0, maximumTitleLength).join('');

export const count = (number, singular) => `${number} ${singular}${number === 1 ? '' : 's'}`;
