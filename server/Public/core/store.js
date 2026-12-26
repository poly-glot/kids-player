export const createStore = (initialState) => {
    let state = initialState;
    const listeners = new Set();

    const get = () => state;

    const set = (changes) => {
        state = { ...state, ...changes };
        listeners.forEach((listener) => listener());
    };

    const watch = (select, onChange) => {
        let previous;

        const listener = () => {
            const selected = select(state);
            const signature = JSON.stringify(selected);
            if (signature === previous) return;

            previous = signature;
            onChange(selected);
        };

        listeners.add(listener);
        listener();
    };

    return { get, set, watch };
};
