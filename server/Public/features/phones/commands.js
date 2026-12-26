import { api } from '../../core/api.js';
import { phoneFailure } from '../../core/failures.js';
import { selectedPhone } from '../../core/state.js';

const downloadingText = {
    load: 'The phone is downloading that video. It plays when it is ready.',
    sync: 'The phone is fetching its videos.',
};

export const createCommands = ({ onError, store, toast }) => async (type, values = {}) => {
    const phone = selectedPhone(store.get());
    if (!phone) {
        toast('Connect a phone first.');
        return false;
    }

    try {
        const { reason, status } = await api.runCommand(phone.id, { type, ...values });

        if (status === 'error') toast(phoneFailure(reason));
        if (status === 'downloading') toast(downloadingText[type]);

        return status !== 'error';
    } catch (error) {
        onError(error);

        return false;
    }
};
