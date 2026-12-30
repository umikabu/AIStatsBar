(() => {
  const THEME_STORAGE_KEY = 'aistatsbar-theme';
  const THEME_ORDER = ['system', 'light', 'dark'];

  const COMMANDS = {
    source: 'git clone https://github.com/umikabu/AIStatsBar.git && cd AIStatsBar && ./Scripts/build-app.sh',
    verify: 'shasum -a 256 -c SHA256SUMS.txt',
    cli: 'swift run aistatsbar-cli',
    cask: 'brew install --cask umikabu/tap/aistatsbar'
  };

  const STAGE_VIEWS = {
    popover: {
      dark: './assets/screenshots/popover-all-dark.png',
      light: './assets/screenshots/popover-all-light.png',
      caption: 'Concentric weekly/5h rings, sustainable pace ticks, live active sessions, and multi-account switcher pills.'
    },
    cost: {
      dark: './assets/screenshots/cost-analytics-dark.png',
      light: './assets/screenshots/cost-analytics-dark.png',
      caption: 'Hover cost dashboard with Session / Day / Week / Month stacked bars, Avg $/day, $/1M, and project totals.'
    },
    mcp: {
      dark: './assets/screenshots/mcp-hub-dark.png',
      light: './assets/screenshots/mcp-hub-dark.png',
      caption: '1-year local MCP & built-in tool telemetry paired with 4-layer server and tool descriptions.'
    },
    git: {
      dark: './assets/screenshots/source-control-dark.png',
      light: './assets/screenshots/source-control-dark.png',
      caption: 'Auto-discovered repositories, worktree deduplication, SwiftUI Canvas branch DAG, and AI commit attribution.'
    }
  };

  let activeStageView = 'popover';

  function resolveEffectiveTheme(pref) {
    if (pref === 'light' || pref === 'dark') {
      return pref;
    }
    return window.matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark';
  }

  function applyTheme(pref) {
    const effective = resolveEffectiveTheme(pref);
    document.documentElement.dataset.themePref = pref;
    document.documentElement.dataset.theme = effective;

    try {
      localStorage.setItem(THEME_STORAGE_KEY, pref);
    } catch (_) {}

    const toggle = document.getElementById('theme-toggle');
    if (toggle) {
      const next = THEME_ORDER[(THEME_ORDER.indexOf(pref) + 1) % THEME_ORDER.length];
      toggle.setAttribute('aria-label', `Theme: ${pref}. Switch to ${next}`);
      toggle.setAttribute('title', `Theme: ${pref} (click for ${next})`);
    }

    const stripImg = document.getElementById('menubar-strip-img');
    if (stripImg) {
      stripImg.src = effective === 'light'
        ? './assets/screenshots/menubar-strip-light.png'
        : './assets/screenshots/menubar-strip-dark.png';
    }

    updateStagePreview();
  }

  function updateStagePreview() {
    const effective = document.documentElement.dataset.theme === 'light' ? 'light' : 'dark';
    const spec = STAGE_VIEWS[activeStageView] || STAGE_VIEWS.popover;
    const img = document.getElementById('stage-preview-img');
    const caption = document.getElementById('stage-caption');

    if (img) {
      const targetSrc = spec[effective];
      if (img.getAttribute('src') !== targetSrc) {
        img.src = targetSrc;
      }
    }
    if (caption) {
      caption.textContent = spec.caption;
    }
  }

  // Theme Toggle Setup
  const initialPref = document.documentElement.dataset.themePref || 'system';
  applyTheme(initialPref);

  const themeBtn = document.getElementById('theme-toggle');
  if (themeBtn) {
    themeBtn.addEventListener('click', () => {
      const current = document.documentElement.dataset.themePref || 'system';
      const next = THEME_ORDER[(THEME_ORDER.indexOf(current) + 1) % THEME_ORDER.length];
      applyTheme(next);
    });
  }

  window.matchMedia('(prefers-color-scheme: light)').addEventListener('change', () => {
    if ((document.documentElement.dataset.themePref || 'system') === 'system') {
      applyTheme('system');
    }
  });

  // Hero Stage Switcher
  document.querySelectorAll('[data-stage-view]').forEach((btn) => {
    btn.addEventListener('click', () => {
      const view = btn.getAttribute('data-stage-view');
      if (!view || !STAGE_VIEWS[view]) return;
      activeStageView = view;
      document.querySelectorAll('[data-stage-view]').forEach((item) => {
        const active = item === btn;
        item.classList.toggle('is-active', active);
        item.setAttribute('aria-selected', String(active));
      });
      updateStagePreview();
    });
  });

  // Terminal Tabs & Clipboard Copy
  const cmdEl = document.getElementById('terminal-command-text');
  const copyBtn = document.getElementById('copy-command-btn');
  const copyLabel = document.getElementById('copy-btn-label');

  document.querySelectorAll('[data-cmd-tab]').forEach((tab) => {
    tab.addEventListener('click', () => {
      const key = tab.getAttribute('data-cmd-tab');
      if (!key || !COMMANDS[key]) return;
      document.querySelectorAll('[data-cmd-tab]').forEach((item) => {
        const active = item === tab;
        item.classList.toggle('is-active', active);
        item.setAttribute('aria-selected', String(active));
      });
      if (cmdEl) {
        cmdEl.textContent = COMMANDS[key];
      }
    });
  });

  if (copyBtn && cmdEl && copyLabel) {
    copyBtn.addEventListener('click', async () => {
      try {
        await navigator.clipboard.writeText(cmdEl.textContent || '');
        copyLabel.textContent = 'Copied';
        setTimeout(() => {
          copyLabel.textContent = 'Copy';
        }, 1600);
      } catch (_) {}
    });
  }

  // Non-blocking GitHub Release & Star Count Hydration
  async function hydrateGitHubMetadata() {
    try {
      const [repoRes, relRes] = await Promise.all([
        fetch('https://api.github.com/repos/umikabu/AIStatsBar', { headers: { Accept: 'application/vnd.github+json' } }),
        fetch('https://api.github.com/repos/umikabu/AIStatsBar/releases/latest', { headers: { Accept: 'application/vnd.github+json' } })
      ]);

      if (repoRes.ok) {
        const repoData = await repoRes.json();
        const stars = Number(repoData.stargazers_count);
        const starEl = document.getElementById('github-stars');
        if (starEl && Number.isFinite(stars) && stars > 0) {
          starEl.textContent = stars >= 1000 ? `${(stars / 1000).toFixed(1)}k` : String(stars);
          starEl.hidden = false;
        }
      }

      if (relRes.ok) {
        const relData = await relRes.json();
        if (typeof relData.tag_name === 'string' && relData.tag_name.trim()) {
          document.querySelectorAll('[data-latest-version]').forEach((el) => {
            el.textContent = relData.tag_name.trim();
          });
        }
      }
    } catch (_) {
      // Offline / rate-limited fallback keeps static v1.1.1 badge
    }
  }

  hydrateGitHubMetadata();
})();
