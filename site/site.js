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

// the visitor's system first in each download list
const os = /Win/.test(navigator.userAgent) ? 'win'
  : /Mac/.test(navigator.userAgent) ? 'mac'
  : /Linux|X11/.test(navigator.userAgent) ? 'linux' : '';
if (os) {
  $$('[data-downloads]').forEach((box) => {
    const mine = box.querySelector(`[data-os="${os}"]`);
    if (mine) { mine.classList.add('yours'); box.prepend(mine); }
  });
}

const mb = (bytes) => `${(bytes / 1048576).toFixed(1)} MB`;

// the latest release: its version, and each download's own file and size (every link already
// points at the release page, so the page works without this)
fetch('https://api.github.com/repos/flint-editor/flint/releases/latest')
  .then((r) => (r.ok ? r.json() : null))
  .then((release) => {
    if (!release || !release.tag_name) return;
    const v = release.tag_name;
    $$('[data-version]').forEach((el) => { el.textContent = v; });
    $$('[data-version-text]').forEach((el) => { el.textContent = `flint ${v} is out`; });
    const day = new Date(release.published_at).toLocaleDateString(undefined, { year: 'numeric', month: 'short', day: 'numeric' });
    $$('[data-release]').forEach((el) => { el.textContent = `flint ${v}, released ${day}`; });
    const assets = release.assets || [];
    $$('[data-asset]').forEach((link) => {
      const want = link.dataset.asset;
      const asset = assets.find((a) => a.name === want || a.name.endsWith('-' + want));
      if (!asset) return;
      link.href = asset.browser_download_url;
      const size = link.querySelector('[data-size]');
      if (size) size.textContent = `· ${mb(asset.size)}`;
    });
  })
  .catch(() => {});
