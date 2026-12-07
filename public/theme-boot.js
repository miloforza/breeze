(function () {
  try {
    var root = document.documentElement;
    var native = !!window.MeloNative;
    var tv = native && (window.MeloNative.isTelevision && window.MeloNative.isTelevision() === true);
    var raw = localStorage.getItem('melo.library.v1');
    var parsed = raw ? JSON.parse(raw) : null;
    var s = parsed && parsed.settings && typeof parsed.settings === 'object' ? parsed.settings : {};
    var theme;
    if (tv) {
      theme = s.theme === 'oled' ? 'oled' : 'dark';
      root.dataset.theme = theme;
      root.dataset.oledGlow = s.oledArtworkTint === true ? 'on' : 'off';
      root.dataset.liquidSearch = 'off';
      var metaTv = document.querySelector('meta[name="theme-color"]');
      if (metaTv) metaTv.content = theme === 'oled' ? '#000000' : '#101a27';
    } else {
      var choice = s.theme;
      if (!native && choice === 'oled') choice = 'dark';
      theme = choice;
      if (theme === 'system') {
        theme = window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';
      }
      if (theme !== 'light' && theme !== 'dark' && theme !== 'oled') theme = 'light';
      root.dataset.theme = theme;
      root.dataset.oledGlow = s.oledArtworkTint === true ? 'on' : 'off';
      root.dataset.liquidSearch = s.liquidGlassSearch === false ? 'off' : 'on';
      var meta = document.querySelector('meta[name="theme-color"]');
      if (meta) meta.content = theme === 'oled' ? '#000000' : theme === 'dark' ? '#101a27' : '#f6f8fb';
    }

    var presets = {
      breeze: {
        light: ['#233c68', '#ffffff', '#e6edf7', '35, 60, 104'],
        dark: ['#96b7ef', '#172439', '#293a51', '150, 183, 239'],
        oled: ['#a9c7ff', '#000000', '#111d2e', '169, 199, 255']
      },
      orchid: {
        light: ['#8e2d74', '#ffffff', 'rgba(142, 45, 116, 0.13)', '142, 45, 116'],
        dark: ['#e59ad0', '#0b111a', 'rgba(229, 154, 208, 0.22)', '229, 154, 208'],
        oled: ['#eda8da', '#000000', 'rgba(237, 168, 218, 0.24)', '237, 168, 218']
      },
      red: {
        light: ['#a8202c', '#ffffff', 'rgba(168, 32, 44, 0.13)', '168, 32, 44'],
        dark: ['#f08a92', '#0b111a', 'rgba(240, 138, 146, 0.22)', '240, 138, 146'],
        oled: ['#f5989f', '#000000', 'rgba(245, 152, 159, 0.24)', '245, 152, 159']
      },
      orange: {
        light: ['#9b4308', '#ffffff', 'rgba(155, 67, 8, 0.13)', '155, 67, 8'],
        dark: ['#f0a66e', '#0b111a', 'rgba(240, 166, 110, 0.22)', '240, 166, 110'],
        oled: ['#f5b07c', '#000000', 'rgba(245, 176, 124, 0.24)', '245, 176, 124']
      },
      green: {
        light: ['#1b6d47', '#ffffff', 'rgba(27, 109, 71, 0.13)', '27, 109, 71'],
        dark: ['#79cfa5', '#0b111a', 'rgba(121, 207, 165, 0.22)', '121, 207, 165'],
        oled: ['#86d8b0', '#000000', 'rgba(134, 216, 176, 0.24)', '134, 216, 176']
      },
      teal: {
        light: ['#12696c', '#ffffff', 'rgba(18, 105, 108, 0.13)', '18, 105, 108'],
        dark: ['#6ecfd2', '#0b111a', 'rgba(110, 207, 210, 0.22)', '110, 207, 210'],
        oled: ['#7cd8db', '#000000', 'rgba(124, 216, 219, 0.24)', '124, 216, 219']
      },
      blue: {
        light: ['#1d53b2', '#ffffff', 'rgba(29, 83, 178, 0.13)', '29, 83, 178'],
        dark: ['#84b5fb', '#0b111a', 'rgba(132, 181, 251, 0.22)', '132, 181, 251'],
        oled: ['#94c0ff', '#000000', 'rgba(148, 192, 255, 0.24)', '148, 192, 255']
      },
      purple: {
        light: ['#5639ad', '#ffffff', 'rgba(86, 57, 173, 0.13)', '86, 57, 173'],
        dark: ['#b7a1f5', '#0b111a', 'rgba(183, 161, 245, 0.22)', '183, 161, 245'],
        oled: ['#c3b0fa', '#000000', 'rgba(195, 176, 250, 0.24)', '195, 176, 250']
      }
    };
    var accent = typeof s.accent === 'string' && Object.prototype.hasOwnProperty.call(presets, s.accent) ? s.accent : 'breeze';
    root.dataset.accent = s.accent === 'artwork' ? 'artwork' : accent;
    var tok = presets[accent][theme];
    if (tok) {
      root.style.setProperty('--accent', tok[0]);
      root.style.setProperty('--accent-ink', tok[1]);
      root.style.setProperty('--accent-soft', tok[2]);
      root.style.setProperty('--accent-rgb', tok[3]);
    }
  } catch (e) {}
})();
