const retryDelays = [500, 1000, 2000, 5000];
const pollDelay = 3000;

export const connectLive = ({ fetchSnapshot, onClosed, onEvent, onOpen, onSnapshot }) => {
    let socket;
    let retry;
    let nextPoll;
    let failures = 0;
    let isOpen = false;
    let isStopped = false;

    const open = () => {
        const scheme = location.protocol === 'https:' ? 'wss' : 'ws';
        socket = new WebSocket(`${scheme}://${location.host}/api/events`);

        socket.addEventListener('open', () => {
            failures = 0;
            isOpen = true;
            onOpen();
        });
        socket.addEventListener('message', ({ data }) => onEvent(JSON.parse(data)));
        socket.addEventListener('close', () => {
            if (isStopped) return;

            retry = setTimeout(open, retryDelays[Math.min(failures, retryDelays.length - 1)]);
            failures += 1;
            if (!isOpen) return;

            isOpen = false;
            onClosed();
        });
    };

    const poll = async () => {
        const snapshot = isOpen ? null : await fetchSnapshot().catch(() => null);
        if (isStopped) return;

        nextPoll = setTimeout(poll, pollDelay);
        if (isOpen) return;

        if (snapshot) onSnapshot(snapshot);
        else onClosed();
    };

    open();
    poll();

    return () => {
        isStopped = true;
        clearTimeout(retry);
        clearTimeout(nextPoll);
        socket.close();
    };
};
