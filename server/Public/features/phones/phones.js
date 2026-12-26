import { part, setOptions, setText } from '../../core/dom.js';
import { selectedPhone } from '../../core/state.js';

const statusText = ({ isLive, phones }) => {
    if (!isLive) return 'Reconnecting to the server';
    if (phones.length === 0) return 'No phone connected';
    if (phones.length === 1) return `${phones[0].device} connected`;

    return `${phones.length} phones connected`;
};

export const createPhones = ({ onSignOut, store }) => {
    const root = document.getElementById('phones');
    const picker = part(root, 'picker');
    const select = picker.querySelector('select');
    const signOut = part(root, 'sign-out');

    select.addEventListener('change', () => store.set({ selectedPhoneId: select.value }));
    signOut.addEventListener('click', onSignOut);

    store.watch(({ server }) => server.name, (name) => setText(part(root, 'name'), name));

    store.watch(
        (state) => ({
            isLive: state.isLive,
            phones: state.phones.map(({ address, device, id }) => ({ address, device, id })),
            selectedId: selectedPhone(state)?.id ?? '',
        }),
        ({ isLive, phones, selectedId }) => {
            const options = phones.map(({ address, device, id }) => ({ label: `${device} (${address})`, value: id }));

            picker.hidden = phones.length < 2;
            setOptions(select, options, selectedId);
            setText(part(root, 'status'), statusText({ isLive, phones }));
        },
    );

    return {
        showSignOut: (isShown) => {
            signOut.hidden = !isShown;
        },
    };
};
