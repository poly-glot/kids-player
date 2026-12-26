import { api } from './core/api.js';
import { phoneFailure } from './core/failures.js';
import { connectLive } from './core/live.js';
import { initialState, videosAddedSince } from './core/state.js';
import { createStore } from './core/store.js';
import { toast } from './core/toast.js';
import { createLibrary } from './features/library/library.js';
import { createNowPlaying } from './features/now-playing/now-playing.js';
import { createCommands } from './features/phones/commands.js';
import { createPhones } from './features/phones/phones.js';
import { createSignIn } from './features/sign-in/sign-in.js';
import { createUploads } from './features/uploads/uploads.js';
import { createYouTubeImport } from './features/uploads/youtube.js';

const store = createStore(initialState);
const panel = document.getElementById('panel');
const signIn = createSignIn({ onSignedIn: () => start() });
let disconnect = null;

const bootRetryDelay = 3000;
const unreachable = document.getElementById('unreachable');

const downloadText = ({ reason, status }) => (status === 'ok' ? 'The phone has finished downloading.' : phoneFailure(reason));

const eventHandlers = {
    downloadFinished: ({ result }) => toast(downloadText(result)),
    importFinished: (event) => youtube.finished(event),
    phones: ({ phones }) => store.set({ phones, statesReceivedAt: performance.now() }),
    videos: ({ videos }) => store.set({ videos }),
};

const fetchSnapshot = async () => {
    const [phones, videos] = await Promise.all([api.phones(), api.videos()]);

    return { phones, videos };
};

const showSnapshot = ({ phones, videos }) => {
    const added = videosAddedSince(store.get().videos, videos);

    store.set({ isLive: true });
    eventHandlers.phones({ phones });
    eventHandlers.videos({ videos });
    youtube.reconcile(added);
};

const stop = (session) => {
    disconnect?.();
    disconnect = null;
    panel.hidden = true;
    store.set({ phones: [] });
    signIn.show(session);
};

const checkSession = async () => {
    const session = await api.session();
    if (!session.isSignedIn) stop(session);

    return session;
};

const onError = (error) => {
    if (error.status === 401) return checkSession().catch(onError);

    toast(error.message);
};

const signOut = () => api.signOut().then(checkSession).catch(onError);
const phones = createPhones({ onSignOut: signOut, store });

const start = async () => {
    const session = await checkSession();
    if (!session.isSignedIn || disconnect) return;

    const server = await api.server();
    store.set({ server });
    signIn.hide();
    panel.hidden = false;
    phones.showSignOut(session.usesPassword);

    disconnect = connectLive({
        fetchSnapshot,
        onClosed: () => {
            store.set({ isLive: false, phones: [] });
            checkSession().catch(() => {});
        },
        onEvent: (event) => eventHandlers[event.type]?.(event),
        onOpen: () => store.set({ isLive: true }),
        onSnapshot: showSnapshot,
    });
};

const runCommand = createCommands({ onError, store, toast });
createNowPlaying({ runCommand, store });
createLibrary({ onError, runCommand, store });
createUploads({ onError, toast });
const youtube = createYouTubeImport({ onError, toast });

const boot = async () => {
    try {
        await start();
        unreachable.hidden = true;
    } catch (error) {
        if (error.status !== 0) return onError(error);

        unreachable.hidden = false;
        setTimeout(boot, bootRetryDelay);
    }
};

boot();
