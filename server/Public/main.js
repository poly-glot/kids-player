import { api } from './core/api.js';
import { phoneFailure } from './core/failures.js';
import { connectLive } from './core/live.js';
import { initialState } from './core/state.js';
import { createStore } from './core/store.js';
import { toast } from './core/toast.js';
import { createLibrary } from './features/library/library.js';
import { createNowPlaying } from './features/now-playing/now-playing.js';
import { createCommands } from './features/phones/commands.js';
import { createPhones } from './features/phones/phones.js';
import { createSignIn } from './features/sign-in/sign-in.js';
import { createUploads } from './features/uploads/uploads.js';

const store = createStore(initialState);
const panel = document.getElementById('panel');
const signIn = createSignIn({ onSignedIn: () => start() });
let disconnect = null;

const eventHandlers = {
    downloadFinished: ({ result }) =>
        toast(result.status === 'ok' ? 'The phone has finished downloading.' : phoneFailure(result.reason)),
    phones: ({ phones }) => store.set({ phones, statesReceivedAt: performance.now() }),
    videos: ({ videos }) => store.set({ videos }),
};

const stop = (session) => {
    disconnect?.();
    disconnect = null;
    panel.hidden = true;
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

const phones = createPhones({ onSignOut: () => api.signOut().then(checkSession).catch(onError), store });

const start = async () => {
    const session = await checkSession();
    if (!session.isSignedIn || disconnect) return;

    store.set({ server: await api.server() });
    signIn.hide();
    panel.hidden = false;
    phones.showSignOut(session.usesPassword);

    disconnect = connectLive({
        onClosed: () => {
            store.set({ isLive: false, phones: [] });
            checkSession().catch(() => {});
        },
        onEvent: (event) => eventHandlers[event.type]?.(event),
        onOpen: () => store.set({ isLive: true }),
    });
};

const runCommand = createCommands({ onError, store, toast });
createNowPlaying({ runCommand, store });
createLibrary({ onError, runCommand, store });
createUploads({ onError, toast });
start().catch(onError);
