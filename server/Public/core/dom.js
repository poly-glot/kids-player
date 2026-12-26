export const part = (root, name) => root.querySelector(`[data-part="${name}"]`);

export const clone = (templateId) => document.getElementById(templateId).content.firstElementChild.cloneNode(true);

export const setText = (element, text) => {
    if (element.textContent !== text) element.textContent = text;
};

export const setOptions = (select, options, value) => {
    const signature = JSON.stringify(options);

    if (select.dataset.signature !== signature) {
        const elements = options.map(({ label, value: optionValue }) => new Option(label, optionValue));
        select.replaceChildren(...elements);
        select.dataset.signature = signature;
    }

    select.value = value;
};

export const askInDialog = (dialog) => new Promise((resolve) => {
    dialog.returnValue = '';
    dialog.querySelector('[data-action="cancel"]').onclick = () => dialog.close();
    dialog.addEventListener('close', () => resolve(dialog.returnValue === 'confirm'), { once: true });
    dialog.showModal();
});
