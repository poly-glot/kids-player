const visibleFor = 6000;
const maximumToasts = 3;

export const toast = (message) => {
    const container = document.getElementById('toasts');
    const element = document.createElement('p');
    element.className = 'toast';
    element.textContent = message;
    container.append(element);

    while (container.childElementCount > maximumToasts) container.firstElementChild.remove();

    setTimeout(() => element.remove(), visibleFor);
};
