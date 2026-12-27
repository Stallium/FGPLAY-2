// Stand-in for RPG Maker MV 1.6's rpg_core.js: only what FGplay's adapter
// meets, written the way MV writes it.
Object.defineProperty(Array.prototype, "contains", { enumerable: false, value: function(element) { return this.indexOf(element) >= 0; } });
function Utils() {}
Utils.isNwjs = function() {
    return typeof require === 'function' && typeof process === 'object';
};
Utils.isOptionValid = function(name) {
    if (location.search.slice(1).split('&').contains(name)) {return 1;};
    if (typeof nw !== "undefined" && nw.App.argv.length > 0 && nw.App.argv[0].split('&').contains(name)) {return 1;};
    return 0;
};
function WebAudio() {}
WebAudio._context = {
    state: "running",
    suspend: function() { this.state = "suspended"; return Promise.resolve(); },
    resume: function() { this.state = "running"; return Promise.resolve(); }
};
function Input() {}
Input.keyMapper = { 9: 'tab', 13: 'ok', 16: 'shift', 27: 'escape', 32: 'ok', 33: 'pageup', 34: 'pagedown', 37: 'left', 38: 'up', 39: 'right', 40: 'down', 88: 'escape', 90: 'ok' };
Input.clears = 0;
Input.keyEvents = [];
Input.initialize = function() {
    this.clear();
    document.addEventListener('keydown', this._onKeyDown.bind(this));
    document.addEventListener('keyup', this._onKeyUp.bind(this));
};
Input.clear = function() { this._currentState = {}; this.clears++; };
Input._onKeyDown = function(event) {
    this.keyEvents.push('down:' + event.keyCode);
    var buttonName = this.keyMapper[event.keyCode];
    if (buttonName) { this._currentState[buttonName] = true; }
};
Input._onKeyUp = function(event) {
    this.keyEvents.push('up:' + event.keyCode);
    var buttonName = this.keyMapper[event.keyCode];
    if (buttonName) { this._currentState[buttonName] = false; }
};
