/* Remote control adapter, injected only for Android UI_MODE_TYPE_TELEVISION. */
import {localizeStatic, t as tr} from './i18n.js';
(function () {
  'use strict';
  if (!document.body.classList.contains('android-tv') || window.__breezeTvKey) return;
  var selector = 'button,input:not([type="hidden"]),select,textarea,a[href],summary,[role="button"],[tabindex]';
  var navIcons = {
    search: '<circle cx="10.5" cy="10.5" r="6.5"/><path d="m16 16 5 5"/>',
    home: '<path d="m3 10 9-7 9 7v11h-6v-7H9v7H3Z"/>',
    library: '<path d="M4 4v16M9 4v16M14 4l5 16M20 4l3 16"/>',
    playing: '<path d="M3 10v4M7 6v12M12 3v18M17 7v10M21 10v4"/>',
    queue: '<path d="M3 5h18M3 10h18M3 15h10M17 14v8m-3-5 3-3 3 3"/>',
    refresh: '<path d="M20 11a8 8 0 1 0-2.3 5.7"/><path d="M20 4v7h-7"/>',
    settings: '<path d="M19.21,9.02 L21.52,10.15 L21.52,13.85 L19.21,14.98 L20.04,17.42 L17.42,20.04 L14.98,19.21 L13.85,21.52 L10.15,21.52 L9.02,19.21 L6.58,20.04 L3.96,17.42 L4.79,14.98 L2.48,13.85 L2.48,10.15 L4.79,9.02 L3.96,6.58 L6.58,3.96 L9.02,4.79 L10.15,2.48 L13.85,2.48 L14.98,4.79 L17.42,3.96 L20.04,6.58 Z"/><circle cx="12" cy="12" r="3.3"/>'
  };
  function navSvg(name) {
    return '<span class="tv-nav-icon" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">' + (navIcons[name] || navIcons.home) + '</svg></span>';
  }
  var pendingTarget = '', pendingAt = 0, imeVisible = false, editing = null, previousScope = null, scheduled = false;

  function setPendingFocus(kind) {
    pendingTarget = kind || '';
    pendingAt = pendingTarget ? Date.now() : 0;
  }
  function isLoadingMain() {
    return !!document.querySelector('#track-list .spinner, #genre-page [role="status"]');
  }
  function visible(element) {
    if (!element || !element.isConnected || element.disabled || element.tabIndex < 0
        || element.closest('[hidden],[inert],[aria-hidden="true"],.hidden')) return false;
    var rect = element.getBoundingClientRect();
    if (rect.width <= 0 || rect.height <= 0) return false;
    return getComputedStyle(element).visibility !== 'hidden';
  }
  function scope() {
    var m3Menu = document.getElementById('m3-menu-backdrop');
    if (m3Menu && !m3Menu.classList.contains('hidden') && !m3Menu.hidden) return m3Menu;
    var modal = document.getElementById('modal-backdrop');
    if (modal && !modal.classList.contains('hidden') && !modal.hidden) return document.getElementById('modal');
    var queue = document.querySelector('.breeze-queue-backdrop');
    if (queue && !queue.hidden && !queue.inert) return queue;
    var player = document.getElementById('breeze-now-playing');
    if (player && !player.hidden && !player.inert) return player;
    if (document.body.classList.contains('library-open')) return document.getElementById('library-sidebar');
    return document.body;
  }
  function candidates(root) {
    var result = [];
    var all = root.querySelectorAll(selector);
    for (var i = 0; i < all.length; i++) {
      var element = all[i];
      if (element.disabled || element.tabIndex < 0) continue;
      if (element.matches('.breeze-track-name,.breeze-track-grid,.track-number,#open-now-playing,#home-button,.library-backdrop,.drawer-backdrop,[data-library-menu]')) continue;
      if (element.closest('[hidden],[inert],[aria-hidden="true"],.hidden,.player-bar,.row-actions,.breeze-card-actions,.podcast-episode-actions')) continue;
      var rect = element.getBoundingClientRect();
      if (rect.width <= 0 || rect.height <= 0) continue;
      result.push(element);
    }
    return result;
  }
  function menuTargetFor(element) {
    if (!element || !element.closest || scope() !== document.body) return null;
    var row = element.closest('.track-row');
    if (row) {
      var btn = row.querySelector('[data-track-menu]');
      return btn ? { type: 'click', button: btn } : null;
    }
    var card = element.closest('.breeze-track-card');
    if (card) {
      var cardBtn = card.querySelector('[data-breeze-menu]');
      return cardBtn ? { type: 'click', button: cardBtn } : null;
    }
    var quick = element.closest('.breeze-quick-pick');
    if (quick && quick.dataset.breezePlay != null) {
      return { type: 'quick', el: quick, key: quick.dataset.breezePlay };
    }
    var libRow = element.closest('.library-result');
    if (libRow) {
      var libBtn = libRow.querySelector('[data-library-menu]');
      return libBtn ? { type: 'click', button: libBtn } : null;
    }
    var epRow = element.closest('.podcast-episode');
    if (epRow) {
      var epBtn = epRow.querySelector('[data-episode-menu]');
      return epBtn ? { type: 'click', button: epBtn } : null;
    }
    return null;
  }
  var contextHint = null;
  function updateContextHint(element) {
    if (!contextHint) return;
    var nextHidden = !menuTargetFor(element || document.activeElement);
    if (contextHint.hidden !== nextHidden) contextHint.hidden = nextHidden;
  }
  function focus(element) {
    if (!element) return;
    editing = null;
    element.focus({preventScroll: true});
    element.scrollIntoView({block: 'nearest', inline: 'nearest', behavior: 'auto'});
    updateContextHint(element);
  }
  function firstMatching(selectors) {
    for (var i = 0; i < selectors.length; i++) {
      var nodes = document.querySelectorAll(selectors[i]);
      for (var j = 0; j < nodes.length; j++) if (visible(nodes[j])) return nodes[j];
    }
    return null;
  }
  function firstContent() {
    return firstMatching([
      '#catalog-play',
      '#track-list .track-copy',
      '#genre-play',
      '#catalog-results .catalog-card',
      '#genre-playlists [data-genre-playlist]',
      '#home-page .breeze-quick-pick',
      '#home-page .breeze-track-art',
      '#catalog-shelves .catalog-shelf-card',
      '#home-page [data-breeze-genre]',
      '#home-page [data-breeze-query]',
      '#home-page [data-breeze-daily]',
      '#library-page .library-collection',
      '#podcasts-page .podcast-show',
      '#podcasts-page [data-episode-play]',
      '#podcasts-page [data-podcast-add]',
      '#empty-search',
      '#genre-retry',
      '#genre-home'
    ]);
  }
  function targetForPending(kind) {
    if (kind === 'genre') {
      return firstMatching(['#track-list .track-copy', '#genre-play', '#genre-playlists [data-genre-playlist]', '#genre-retry', '#genre-home']);
    }
    if (kind === 'search') {
      return firstMatching(['#catalog-play', '#track-list .track-copy', '#genre-play', '#catalog-results .catalog-card', '#catalog-shelves .catalog-shelf-card', '#empty-search']);
    }
    if (kind === 'collection') {
      return firstMatching(['#catalog-play', '#track-list .track-copy', '#genre-play', '#catalog-results .catalog-card', '#catalog-shelves .catalog-shelf-card', '#genre-playlists [data-genre-playlist]', '#play-all', '#empty-search', '[data-podcast-add]', '#library-page .library-collection', '.podcast-show', '[data-episode-play]']);
    }
    if (kind === 'home') {
      return firstMatching(['#home-page .breeze-quick-pick', '#home-page .breeze-track-art', '#home-page [data-breeze-genre]', '#home-page [data-breeze-query]', '#home-page [data-breeze-daily]', '#home-page .breeze-surah']);
    }
    if (kind === 'library') {
      return firstMatching(['#library-page .library-collection', '#library-page .library-search input', '#library-page [data-library-create]']);
    }
    return firstContent();
  }

  var tools = document.createElement('div');
  tools.className = 'tv-browse-tools';
  tools.innerHTML = '<select class="tv-result-picker" aria-label="Result type" data-i18n-aria-label="Result type"></select>';
  document.getElementById('main-panel').prepend(tools);
  var resultPicker = tools.querySelector('.tv-result-picker');
  resultPicker.onchange = function () {
    var button = document.querySelector('[data-search-type="' + resultPicker.value + '"]');
    if (button) { setPendingFocus('search'); button.click(); }
  };

  var playerBar = document.querySelector('.player-bar');
  if (playerBar) {
    contextHint = document.createElement('span');
    contextHint.className = 'tv-context-hint';
    contextHint.id = 'tv-context-hint';
    contextHint.hidden = true;
    contextHint.setAttribute('data-i18n', 'Hold OK for options');
    contextHint.textContent = tr('Hold OK for options');
    playerBar.appendChild(contextHint);
    localizeStatic(contextHint);
  }

  function updateTvControls() {
    var buttons = Array.from(document.querySelectorAll('[data-search-type]'));
    var rawResults = !document.getElementById('search-results-heading').classList.contains('hidden');
    var hideResult = !rawResults || !buttons.length;
    if (resultPicker.hidden !== hideResult) resultPicker.hidden = hideResult;
    if (!hideResult) {
      var options = buttons.map(function (b) { return '<option value="' + b.dataset.searchType + '">' + b.textContent + '</option>'; }).join('');
      if (resultPicker.innerHTML !== options) resultPicker.innerHTML = options;
      var current = buttons.find(function (b) { return b.getAttribute('aria-pressed') === 'true'; });
      if (current && resultPicker.value !== current.dataset.searchType) resultPicker.value = current.dataset.searchType;
    }
    if (tools.hidden !== hideResult) tools.hidden = hideResult;

    var genrePage = document.getElementById('genre-page');
    var inGenre = genrePage && !genrePage.classList.contains('hidden');
    var inHome = !document.getElementById('home-page').classList.contains('hidden');
    var inLibraryPage = !document.getElementById('library-page').classList.contains('hidden');
    var inCatalogCards = !rawResults && !inGenre && !inHome && !inLibraryPage && !document.querySelector('.playlist-actions #playlist-menu[style*="visible"]')
      && !!document.querySelector('.hero-eyebrow') && /PLAYLIST|RESULTS|Album page|Artist page/i.test(document.getElementById('hero-eyebrow')?.textContent || '');
    var libBtn = document.querySelector('[data-main-view="library"]');
    var activeNav = rawResults ? 'search'
      : inGenre ? 'home'
      : inHome ? 'home'
      : inCatalogCards ? 'search'
      : (inLibraryPage || (libBtn && libBtn.classList.contains('active'))) ? 'library'
      : 'home';

    document.querySelectorAll('[data-tv-view]').forEach(function (button) {
      var isSel = button.dataset.tvView === activeNav;
      if (button.classList.contains('active') !== isSel) button.classList.toggle('active', isSel);
    });
  }

  function repairFocus() {
    scheduled = false;
    if (ambientActive) return;
    updateTvControls();
    var root = scope(), active = document.activeElement;
    if (imeVisible || (editing && visible(editing) && root.contains(editing))) return;
    if (pendingTarget && Date.now() - pendingAt > 5000) pendingTarget = '';
    if (pendingTarget && root === document.body) {
      if (!isLoadingMain()) {
        var landing = targetForPending(pendingTarget);
        if (landing) {
          pendingTarget = '';
          focus(landing);
          previousScope = root;
          return;
        }
      } else {
        return;
      }
    }
    if (root !== previousScope || !root.contains(active) || !visible(active)) {
      previousScope = root;
      if (!root.contains(active) || !visible(active)) {
        focus(root === document.body ? (firstContent() || candidates(root)[0]) : candidates(root)[0]);
      }
    }
    updateContextHint();
  }
  function flushRepair() {
    if (scheduled) repairFocus();
  }
  function scheduleRepair() {
    if (!scheduled) {
      scheduled = true;
      requestAnimationFrame(flushRepair);
      setTimeout(flushRepair, 32);
    }
  }
  function textInput(element) {
    return element && (element.tagName === 'TEXTAREA' || element.isContentEditable
      || (element.tagName === 'INPUT' && !/^(range|checkbox|radio|button|submit|reset|file|color|hidden)$/i.test(element.type)));
  }
  function isVolumeRange(element) {
    return element && (element.id === 'volume' || element.id === 'settings-volume' || element.hasAttribute('data-playing-volume'));
  }
  function adjustRange(element, direction) {
    var minimum = Number(element.min || 0), maximum = Number(element.max || 100);
    var step = element.step && element.step !== 'any' ? Number(element.step) : (maximum - minimum) / 100;
    if (element.classList.contains('breeze-seek-range')) step = Math.max(5, step);
    else if (isVolumeRange(element)) step = Math.max(0.05, step);
    var value = Math.min(maximum, Math.max(minimum, Number(element.value) + direction * (step || 1)));
    element.value = String(Math.round(value * 1000) / 1000);
    element.dispatchEvent(new Event('input', {bubbles: true}));
    element.dispatchEvent(new Event('change', {bubbles: true}));
  }

  function findBest(active, pool, direction, crossPenalty) {
    var from = active.getBoundingClientRect(), horizontal = direction === 'left' || direction === 'right';
    var sign = direction === 'left' || direction === 'up' ? -1 : 1;
    var fromMain = horizontal ? (from.left + from.right) / 2 : (from.top + from.bottom) / 2;
    var fromCross = horizontal ? (from.top + from.bottom) / 2 : (from.left + from.right) / 2;
    var best = null, bestScore = Infinity;
    for (var i = 0; i < pool.length; i++) {
      var element = pool[i];
      if (element === active || active.contains(element) || element.contains(active)) continue;
      var rect = element.getBoundingClientRect();
      var main = horizontal ? (rect.left + rect.right) / 2 : (rect.top + rect.bottom) / 2;
      var cross = horizontal ? (rect.top + rect.bottom) / 2 : (rect.left + rect.right) / 2;
      var advance = (main - fromMain) * sign;
      if (advance < 2) continue;
      var crossStart = horizontal ? rect.top : rect.left, crossEnd = horizontal ? rect.bottom : rect.right;
      var fromStart = horizontal ? from.top : from.left, fromEnd = horizontal ? from.bottom : from.right;
      var aligned = crossEnd > fromStart + 2 && crossStart < fromEnd - 2;
      var score = advance + Math.abs(cross - fromCross) * 2 + (aligned ? 0 : crossPenalty);
      if (score < bestScore) { bestScore = score; best = element; }
    }
    return best;
  }

  function railTarget() {
    return document.querySelector('.tv-main-navigation .active') || document.querySelector('[data-tv-view="home"]');
  }

  function move(direction) {
    var root = scope(), list = candidates(root), active = document.activeElement;
    if (!list.length) return;
    var activeIndex = list.indexOf(active);
    if (activeIndex < 0) { focus(list[0]); return; }

    if (root === document.body) {
      var inRail = !!active.closest('.tv-main-navigation');
      var suggestions = document.getElementById('search-suggestions');
      var suggestionsOpen = suggestions && !suggestions.classList.contains('hidden');

      if (active.id === 'search-input' && direction === 'down') {
        if (suggestionsOpen) {
          var firstOpt = suggestions.querySelector('.search-suggest-item');
          if (visible(firstOpt)) { focus(firstOpt); return; }
        }
        if (visible(resultPicker)) { focus(resultPicker); return; }
        var contentDown = firstContent();
        if (contentDown) { focus(contentDown); return; }
      }

      if (suggestionsOpen && active.closest('.search-suggestions')) {
        if (direction === 'up') {
          var prevOpt = findBest(active, Array.from(suggestions.querySelectorAll('.search-suggest-item')).filter(visible), 'up', 900);
          if (prevOpt) { focus(prevOpt); return; }
          var si = document.getElementById('search-input');
          if (visible(si)) { focus(si); return; }
        } else if (direction === 'left') {
          focus(railTarget());
          return;
        }
      }

      // 0.6.77 (Gus): Down stops at the last item (Settings) instead of jumping into the page.
      if (inRail && direction === 'down') {
        var below = findBest(active, list.filter(function (el) { return !!el.closest('.tv-main-navigation'); }), 'down', 700);
        if (below) focus(below);
        return;
      }

      if (inRail && direction === 'right') {
        var rightTarget = firstContent() || (visible(resultPicker) ? resultPicker : null);
        if (rightTarget) { focus(rightTarget); return; }
      }

      if (!inRail && direction === 'left') {
        var nonRail = list.filter(function (el) { return !el.closest('.tv-main-navigation'); });
        // Only stay within content on Left if there is an aligned sibling in the same visual strip/grid/bar.
        var leftSibling = findBest(active, nonRail, 'left', 10000);
        if (leftSibling) {
          var aRect = active.getBoundingClientRect(), lRect = leftSibling.getBoundingClientRect();
          if (lRect.bottom > aRect.top + 2 && lRect.top < aRect.bottom - 2) {
            focus(leftSibling);
            return;
          }
        }
        if (!active.closest('.topbar')) {
          focus(railTarget());
          return;
        }
      }
    }

    var horizontal = direction === 'left' || direction === 'right';
    var best = findBest(active, list, direction, horizontal ? 1200 : 700);
    var updates = !horizontal && root.querySelector('#android-update-settings');
    if (updates) {
      var controls = list.filter(function (element) { return updates.contains(element); });
      if (controls.length) {
        var first = list.indexOf(controls[0]);
        var last = list.indexOf(controls[controls.length - 1]);
        var next = list.indexOf(best);
        // Keep the vertical row in document order even beside wider Settings controls.
        if (activeIndex >= first && activeIndex <= last) {
          best = list[activeIndex + (direction === 'down' ? 1 : -1)] || best;
        } else if (direction === 'down' && activeIndex < first && (activeIndex + 1 === first || next >= first)) {
          best = list[first];
        } else if (direction === 'up' && activeIndex > last && (activeIndex - 1 === last || next >= 0 && next <= last)) {
          best = list[last];
        }
      }
    }
    // 0.6.29: entering an artist page shelf (Albums & Singles, Related artists) vertically starts at its first card.
    var shelfRow = !horizontal && best && best.closest ? best.closest('#catalog-shelves .catalog-shelf-row') : null;
    if (shelfRow && !shelfRow.contains(active)) {
      var firstCard = Array.from(shelfRow.querySelectorAll('.catalog-shelf-card')).filter(visible)[0];
      if (firstCard) best = firstCard;
    }
    if (best) focus(best);
  }

  function openPlayer(attempt) {
    var button = document.getElementById('expand-player');
    if (button && !button.disabled) {
      button.click();
      var toggle = document.querySelector('[data-playing-action="toggle"]');
      if (visible(toggle)) focus(toggle);
      return;
    }
    if ((attempt || 0) < 25) setTimeout(function () { openPlayer((attempt || 0) + 1); }, 100);
  }

  window.__breezeTvMenu = function () {
    if (wakeAmbient()) return true;
    var target = menuTargetFor(document.activeElement);
    if (!target) return false;
    if (target.type === 'click' && target.button) target.button.click();
    else if (target.type === 'quick' && target.key != null) {
      target.el.dispatchEvent(new CustomEvent('breeze:tv-menu', { bubbles: true, detail: { key: target.key } }));
    } else {
      return false;
    }
    scheduleRepair();
    return true;
  };

  window.__breezeTvKey = function (code) {
    if (wakeAmbient()) return 'handled';
    repairFocus();
    var active = document.activeElement, select = code === 23 || code === 66 || code === 160;
    if (select) {
      if (textInput(active)) {
        editing = active;
        active.focus();
        if (active.id === 'search-input') window.__breezeTvLiveInput?.(active.value || '');
        return 'keyboard';
      }
      if (active && active.tagName === 'SELECT') return 'native';
      if (visible(active)) {
        var inQueue = !!active.closest('.breeze-queue-backdrop');
        var plays = !inQueue && active.matches('.track-copy,[data-play],.breeze-track-art,[data-breeze-play],#play-all,#genre-play,#genre-shuffle,.library-result-title,[data-episode-play]');
        active.click();
        if (plays) setTimeout(function () { openPlayer(0); }, 100);
      }
      scheduleRepair();
      return 'handled';
    }
    var direction = ({19: 'up', 20: 'down', 21: 'left', 22: 'right'})[code];
    if (!direction) return 'native';
    if (textInput(active) && editing === active && (code === 21 || code === 22)) return 'native';
    if (active && active.tagName === 'INPUT' && active.type === 'range' && (code === 21 || code === 22)) {
      adjustRange(active, code === 21 ? -1 : 1);
      return 'handled';
    }
    if (active && active.tagName === 'SELECT' && (code === 21 || code === 22)) {
      active.selectedIndex = Math.max(0, Math.min(active.options.length - 1, active.selectedIndex + (code === 21 ? -1 : 1)));
      active.dispatchEvent(new Event('change', {bubbles: true}));
      return 'handled';
    }
    editing = null;
    move(direction);
    return 'handled';
  };

  window.__breezeTvEditInfo = function () {
    var input = editing || document.activeElement;
    if (!textInput(input)) return null;
    var r = (input.type === 'search' ? input.closest('.search-wrap') || input : input).getBoundingClientRect();
    var color = getComputedStyle(input).color.match(/\d+/g) || [0, 0, 0];
    return {
      value: input.value || '',
      search: input.type === 'search' && input.id === 'search-input',
      multiline: input.tagName === 'TEXTAREA',
      password: input.type === 'password',
      number: input.type === 'number',
      url: input.type === 'url',
      x: r.x, y: r.y, width: r.width, height: r.height,
      dark: Number(color[0]) + Number(color[1]) + Number(color[2]) > 384
    };
  };

  window.__breezeTvCommit = function (value, submit) {
    var input = editing || document.activeElement;
    if (!textInput(input)) return;
    input.value = value;
    input.dispatchEvent(new Event('input', {bubbles: true}));
    input.dispatchEvent(new Event('change', {bubbles: true}));
    editing = null;
    if (submit && input.form) {
      window.__breezeTvCloseSuggestions?.();
      setPendingFocus('search');
      input.form.requestSubmit();
    }
  };

  window.__breezeTvIme = function (vis) {
    imeVisible = vis;
    window.__breezeTvImeActive = vis;
    if (!vis) editing = null;
  };

  // 0.6.71 (Gus): on the TV all typing goes through the native editor opened with OK, so a field that only
  // receives D-pad focus must not summon the system keyboard. inputmode=none keeps it editable but keyboard-free.
  function quietKeyboard(element) { if (textInput(element) && element.inputMode !== 'none') element.inputMode = 'none'; }
  quietKeyboard(document.getElementById('search-input')); // in case it was focused before this script ran
  document.addEventListener('focusin', function (event) {
    quietKeyboard(event.target);
    updateContextHint(event.target);
  }, true);

  document.addEventListener('focusout', function (event) {
    if (event.target === editing && event.relatedTarget && !imeVisible) editing = null;
  });

  document.body.addEventListener('click', function (event) {
    var target = event.target.closest('[data-breeze-genre],[data-breeze-query],[data-entity],[data-genre-playlist],[data-library-view],[data-view],[data-suggest-index],#search-back,#search-return,#genre-retry,#genre-home,#genre-play');
    if (!target) return;
    if (target.hasAttribute('data-breeze-genre')) setPendingFocus('genre');
    else if (target.id === 'genre-home') setPendingFocus('home');
    else if (target.id === 'genre-play') { /* play opens player directly */ }
    else if (target.hasAttribute('data-suggest-index')) setPendingFocus('search');
    else setPendingFocus('collection');
  }, true);

  var nav = document.createElement('nav');
  nav.className = 'tv-main-navigation';
  nav.setAttribute('data-i18n-aria-label', 'Main navigation');
  nav.setAttribute('aria-label', tr('Main navigation'));
  nav.innerHTML =
    // 0.6.71 (Gus): no Search item; the search bar sits at the top of every page already.
    '<button type="button" data-tv-view="home">' + navSvg('home') + '<span data-i18n="Home">Home</span></button>'
    + '<button type="button" data-tv-view="library">' + navSvg('library') + '<span data-i18n="Library">Library</span></button>'
    + '<button type="button" data-tv-view="playing">' + navSvg('playing') + '<span data-i18n="Now playing">Now playing</span></button>'
    + '<button type="button" data-tv-view="queue">' + navSvg('queue') + '<span data-i18n="Queue">Queue</span></button>'
    // 0.6.77 (Gus): Refresh, the TV's pull to refresh: syncs the account, then rebuilds and refreshes Home.
    + '<button type="button" data-tv-view="refresh">' + navSvg('refresh') + '<span data-i18n="Refresh">Refresh</span></button>'
    + '<button type="button" data-tv-view="settings">' + navSvg('settings') + '<span data-i18n="Settings">Settings</span></button>';
  document.body.append(nav);
  localizeStatic(tools);
  localizeStatic(nav);
  updateTvControls();

  nav.addEventListener('click', function (event) {
    var btn = event.target.closest('[data-tv-view]');
    if (!btn) return;
    var view = btn.dataset.tvView;
    if (view === 'playing') { openPlayer(0); return; }
    if (view === 'settings') { document.getElementById('settings-button').click(); return; }
    if (view === 'refresh') { if (typeof window.__breezeRefreshHome === 'function') window.__breezeRefreshHome(); return; }
    if (view === 'home') setPendingFocus('home');
    else if (view === 'library') setPendingFocus('library');
    var button = document.querySelector('[data-main-view="' + view + '"]');
    if (button) button.click();
  });

  document.getElementById('search-form').addEventListener('submit', function () {
    setPendingFocus('search');
  });

  new MutationObserver(function () {
    if (ambientActive || scheduled) return;
    var root = scope(), active = document.activeElement;
    if (pendingTarget || root !== previousScope || !root.contains(active) || !visible(active)) {
      scheduleRepair();
    } else {
      updateTvControls();
    }
  }).observe(document.body, {subtree: true, childList: true, attributes: true, attributeFilter: ['class', 'hidden', 'inert', 'aria-hidden', 'disabled']});
  scheduleRepair();

  // Phase 3B: Android TV Ambient / Burn-In Saver during active playback.
  var saver = document.createElement('section');
  saver.id = 'tv-ambient-saver';
  saver.className = 'tv-ambient-saver';
  saver.hidden = true;
  saver.setAttribute('aria-hidden', 'true');
  saver.dataset.ambientActive = 'false';
  saver.innerHTML =
    '<div class="tv-ambient-card">'
    + '<div class="tv-ambient-art" data-ambient-art>' + navSvg('playing') + '</div>'
    + '<div class="tv-ambient-copy">'
    + '<span class="tv-ambient-status"><span class="tv-ambient-dot" aria-hidden="true"></span><span data-i18n="Now playing">Now playing</span></span>'
    + '<strong data-ambient-title></strong>'
    + '<span data-ambient-artist></span>'
    + '<small class="tv-ambient-hint" data-i18n="Press any key to return">Press any key to return</small>'
    + '</div></div>';
  document.body.append(saver);
  localizeStatic(saver);

  var ambientCard = saver.querySelector('.tv-ambient-card');
  var ambientArt = saver.querySelector('[data-ambient-art]');
  var ambientTitle = saver.querySelector('[data-ambient-title]');
  var ambientArtist = saver.querySelector('[data-ambient-artist]');
  var ambientIdleTimer = null;
  var ambientDriftTimer = null;
  var ambientActive = false;
  window.__breezeTvAmbientActive = false;
  var ambientDriftIndex = 0;
  var ambientArtThumb = '';
  var ambientOffsets = [
    [-42, -22],
    [36, -18],
    [44, 24],
    [-28, 28],
    [12, -32],
    [-16, 8]
  ];

  function getAmbientTimeoutMs() {
    var custom = Number(window.__breezeTvAmbientTimeoutMs);
    return Number.isFinite(custom) && custom >= 100 ? custom : 90000;
  }

  function currentPlaybackState() {
    var st = window.__breezePlaybackState;
    if (st && typeof st === 'object') return st;
    var titleEl = document.getElementById('player-title');
    var artistEl = document.getElementById('player-artist');
    return {
      playing: document.documentElement.dataset.playbackState === 'playing',
      track: titleEl ? { title: titleEl.textContent || '', artist: artistEl?.textContent || '', thumbnail: '' } : null
    };
  }

  function isAmbientEligible() {
    var st = currentPlaybackState();
    var modal = document.getElementById('modal-backdrop');
    var modalHidden = !modal || modal.classList.contains('hidden') || modal.hidden;
    return Boolean(st?.playing && st?.track && !imeVisible && modalHidden);
  }

  function syncAmbientTrack() {
    var st = currentPlaybackState();
    var track = st?.track;
    if (!track) return;
    ambientTitle.textContent = track.title || '';
    ambientArtist.textContent = track.artist || '';
    var thumb = typeof track.thumbnail === 'string' && /^https:\/\//i.test(track.thumbnail) ? track.thumbnail : '';
    if (thumb !== ambientArtThumb) {
      ambientArtThumb = thumb;
      if (thumb) {
        // 0.6.68 (Gus): the catalogue thumbnail is small (often 60-120 px), so the screensaver asks for the
        // large artwork first and falls back through the smaller sizes to the original.
        var sources = [];
        try { if (typeof window.__breezeArtworkCandidates === 'function') sources = window.__breezeArtworkCandidates(track) || []; } catch (e) { sources = []; }
        if (sources.indexOf(thumb) < 0) sources.push(thumb);
        var position = 0;
        var img = document.createElement('img');
        img.alt = '';
        img.referrerPolicy = 'no-referrer';
        img.onload = function () {
          // YouTube answers a missing large size with a small grey placeholder; try the next size.
          if (img.naturalWidth < 200 && /\/(?:maxresdefault|hq720|sddefault)\./.test(img.src) && position < sources.length) img.src = sources[position++];
        };
        img.onerror = function () {
          if (position < sources.length) { img.src = sources[position++]; return; }
          ambientArt.innerHTML = navSvg('playing');
        };
        img.src = sources[position++];
        ambientArt.replaceChildren(img);
      } else {
        ambientArt.innerHTML = navSvg('playing');
      }
    }
  }

  function applyAmbientDrift() {
    var pair = ambientOffsets[ambientDriftIndex % ambientOffsets.length];
    ambientDriftIndex++;
    ambientCard.style.transform = 'translate3d(' + pair[0] + 'px, ' + pair[1] + 'px, 0)';
  }

  function hideAmbient() {
    clearInterval(ambientDriftTimer);
    ambientDriftTimer = null;
    if (!ambientActive) return false;
    ambientActive = false;
    window.__breezeTvAmbientActive = false;
    document.body.classList.remove('tv-ambient-active');
    saver.hidden = true;
    saver.setAttribute('aria-hidden', 'true');
    saver.dataset.ambientActive = 'false';
    window.dispatchEvent(new Event('breeze:ambient-wake'));
    scheduleRepair();
    return true;
  }

  function showAmbient() {
    if (!isAmbientEligible()) return;
    syncAmbientTrack();
    ambientActive = true;
    window.__breezeTvAmbientActive = true;
    document.body.classList.add('tv-ambient-active');
    saver.hidden = false;
    saver.setAttribute('aria-hidden', 'false');
    saver.dataset.ambientActive = 'true';
    applyAmbientDrift();
    clearInterval(ambientDriftTimer);
    ambientDriftTimer = setInterval(applyAmbientDrift, 30000);
    window.dispatchEvent(new Event('breeze:ambient-enter'));
  }

  function armAmbientTimer() {
    clearTimeout(ambientIdleTimer);
    ambientIdleTimer = null;
    if (!isAmbientEligible()) {
      hideAmbient();
      return;
    }
    ambientIdleTimer = setTimeout(showAmbient, getAmbientTimeoutMs());
  }

  function wakeAmbient() {
    var wasActive = hideAmbient();
    armAmbientTimer();
    return wasActive;
  }

  window.__breezeTvWakeAmbient = wakeAmbient;
  window.__breezeTvUserActivity = function () { wakeAmbient(); };
  window.addEventListener('breeze:playback', function () {
    if (!isAmbientEligible()) {
      clearTimeout(ambientIdleTimer);
      ambientIdleTimer = null;
      hideAmbient();
      return;
    }
    if (ambientActive) syncAmbientTrack();
    else if (!ambientIdleTimer) armAmbientTimer();
  });

  ['keydown', 'pointerdown', 'mousedown', 'wheel', 'touchstart'].forEach(function (type) {
    document.addEventListener(type, function (event) {
      if (ambientActive) {
        wakeAmbient();
        if (type === 'keydown') {
          event.preventDefault();
          event.stopImmediatePropagation();
        }
      } else {
        armAmbientTimer();
      }
    }, true);
  });
  armAmbientTimer();
})();
