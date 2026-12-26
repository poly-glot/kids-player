import { api } from '../../core/api.js';
import { part, setText } from '../../core/dom.js';

export const createSignIn = ({ onSignedIn }) => {
    const root = document.getElementById('sign-in');
    const form = root.querySelector('form');
    const password = form.elements.namedItem('password');
    const button = form.querySelector('button');
    const error = part(root, 'error');

    form.addEventListener('submit', async (event) => {
        event.preventDefault();
        button.disabled = true;
        setText(error, '');

        try {
            await api.signIn(password.value);
            form.reset();
            await onSignedIn();
        } catch ({ message }) {
            setText(error, message);
            password.select();
        } finally {
            button.disabled = false;
        }
    });

    const show = ({ usesPassword }) => {
        root.hidden = false;
        part(root, 'fields').hidden = !usesPassword;
        part(root, 'local-only').hidden = usesPassword;

        if (usesPassword) password.focus();
    };

    const hide = () => {
        root.hidden = true;
    };

    return { hide, show };
};
