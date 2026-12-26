const retryDelays = [500, 1000, 2000, 5000];

export const connectLive = ({ onClosed, onEvent, onOpen }) => {
    let socket;
    let retry;
    let failures = 0;
    let isStopped = false;

    const open = () => {
        const scheme = location.protocol === 'https:' ? 'wss' : 'ws';
        socket = new WebSocket(`${scheme}://${location.host}/api/events`);

        socket.addEventListener('open', () => {
            failures = 0;
            onOpen();
        });
        socket.addEventListener('message', ({ data }) => onEvent(JSON.parse(data)));
        socket.addEventListener('close', () => {
            if (isStopped) return;

            retry = setTimeout(open, retryDelays[Math.min(failures, retryDelays.length - 1)]);
            failures += 1;
            onClosed();
        });
    };

    open();

    return () => {
        isStopped = true;
        clearTimeout(retry);
        socket.close();
    };
};
