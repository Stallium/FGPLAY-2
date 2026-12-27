function StorageManager() {}
StorageManager.save = function(savefileId, json) {
    if (this.isLocalMode()) { this.saveToLocalFile(savefileId, json); } else { this.saveToWebStorage(savefileId, json); }
};
StorageManager.load = function(savefileId) {
    if (this.isLocalMode()) { return this.loadFromLocalFile(savefileId); } else { return this.loadFromWebStorage(savefileId); }
};
StorageManager.exists = function(savefileId) {
    if (this.isLocalMode()) { return this.localFileExists(savefileId); } else { return this.webStorageExists(savefileId); }
};
StorageManager.isLocalMode = function() {
    return Utils.isNwjs();
};
StorageManager.saveToLocalFile = function(savefileId, json) {
    var fs = require('fs');
    var dirPath = this.localFileDirectoryPath();
    if (!fs.existsSync(dirPath)) { fs.mkdirSync(dirPath); }
    fs.writeFileSync(dirPath + 'file' + savefileId + '.rpgsave', json);
};
StorageManager.localFileDirectoryPath = function() {
    var path = require('path');
    var base = path.dirname(process.mainModule.filename);
    return path.join(base, 'save/');
};
StorageManager.saveToWebStorage = function(savefileId, json) {
    localStorage.setItem(this.webStorageKey(savefileId), json);
};
StorageManager.loadFromWebStorage = function(savefileId) {
    return localStorage.getItem(this.webStorageKey(savefileId));
};
StorageManager.webStorageExists = function(savefileId) {
    return !!localStorage.getItem(this.webStorageKey(savefileId));
};
StorageManager.webStorageKey = function(savefileId) {
    if (savefileId < 0) { return 'RPG Config'; } else if (savefileId === 0) { return 'RPG Global'; } else { return 'RPG File%1'.replace('%1', savefileId); }
};
function SceneManager() {}
SceneManager.frameCount = 0;
SceneManager._currentTime = 0;
SceneManager.run = function() {
    Utils.isOptionValid('test');
    Input.initialize();
    this.requestUpdate();
};
SceneManager.requestUpdate = function() { requestAnimationFrame(this.update.bind(this)); };
SceneManager.update = function() { this.frameCount++; this.requestUpdate(); };
SceneManager.terminate = function() { window.close(); };
