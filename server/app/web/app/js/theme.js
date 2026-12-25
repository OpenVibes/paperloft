// Runs before the page is drawn, so there is no flash of the wrong colours.
const t = localStorage.getItem('paperloft-theme');
if (t === 'light' || t === 'dark') document.documentElement.dataset.theme = t;
