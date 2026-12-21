// Install tabs, copy buttons, the feature tour, the theme switcher, and the latest release's version.
const $$ = (sel, root = document) => Array.from(root.querySelectorAll(sel));

$$('[data-tabs]').forEach((box) => {
  const tabs = $$('[role="tab"]', box);
  const pick = (tab) => {
    tabs.forEach((t) => t.setAttribute('aria-selected', String(t === tab)));
    $$('[data-panel]', box).forEach((p) => { p.hidden = p.dataset.panel !== tab.dataset.tab; });
  };
  tabs.forEach((tab) => tab.addEventListener('click', () => pick(tab)));
  if (/Win/.test(navigator.userAgent)) pick(tabs.find((t) => t.dataset.tab === 'win'));
});

$$('.copy').forEach((button) => button.addEventListener('click', async () => {
  const text = button.parentElement.querySelector('code').textContent;
  try {
    await navigator.clipboard.writeText(text);
    button.classList.add('done');
    setTimeout(() => button.classList.remove('done'), 1500);
  } catch (e) { /* clipboard blocked: the command stays selectable */ }
}));

// a list of buttons that swaps one picture
function switcher(listSel, imgSel) {
  const list = document.querySelector(listSel);
  const img = document.querySelector(imgSel);
  if (!list || !img) return;
  const buttons = $$('[role="tab"]', list);
  buttons.forEach((b) => new Image().src = b.dataset.shot);   // warm the cache
  buttons.forEach((b) => b.addEventListener('click', () => {
    buttons.forEach((x) => x.setAttribute('aria-selected', String(x === b)));
    img.classList.add('fade');
    setTimeout(() => { img.src = b.dataset.shot; img.alt = b.textContent.trim().split('\n')[0]; img.classList.remove('fade'); }, 160);
  }));
}
switcher('[data-tour] .tour-list', '[data-tour-img]');
switcher('[data-themes]', '[data-theme-img]');

fetch('https://api.github.com/repos/flint-editor/flint/releases/latest')
  .then((r) => (r.ok ? r.json() : null))
  .then((release) => {
    if (!release || !release.tag_name) return;
    const v = release.tag_name;
    $$('[data-version]').forEach((el) => { el.textContent = v; });
    $$('[data-version-text]').forEach((el) => { el.textContent = `flint ${v} is out`; });
  })
  .catch(() => {});
