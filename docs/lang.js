// The language menu: remember the choice, so automatic detection never overrides it.
document.querySelectorAll('[data-lang-menu]').forEach(function (menu) {
  var current = menu.selectedIndex;
  menu.addEventListener('change', function () {
    var option = menu.options[menu.selectedIndex];
    try { localStorage.setItem('lang', option.dataset.code); } catch (e) { /* storage blocked */ }
    location.href = option.value;
  });
  // Coming back with the Back button: show the language of this page again.
  addEventListener('pageshow', function () { menu.selectedIndex = current; });
});
