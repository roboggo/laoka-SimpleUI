"""Regression test for replacing the RSS tab with a configurable OPDS entry."""
from pathlib import Path
from lupa.lua54 import LuaRuntime

ROOT = Path(__file__).resolve().parents[1]
plugin = ROOT / 'simpleui.koplugin'
lua = LuaRuntime(unpack_returned_tuples=True)
lua.globals().plugin_root = str(plugin)
lua.execute('''
package.path = plugin_root .. "/?.lua;" .. package.path

persisted = {}
local store = {
    get = function(_, k, d) local v = persisted[k]; if v == nil then return d end; return v end,
    set = function(_, k, v) persisted[k] = v end,
    isTrue = function(_, k) return persisted[k] == true end,
}
package.loaded["infra/sui_store"] = store
package.loaded["infra/sui_i18n"] = { translate = function(t) return t end }
package.loaded["libs/libkoreader-lfs"] = { attributes = function() return "file" end }
package.loaded["infra/sui_paths"] = { getPluginDir = function() return "/plugins/simpleui.koplugin/" end }

local toasts = {}
package.loaded["infra/sui_core"] = { Notify = { toast = function(t) toasts[#toasts+1] = t end } }
package.loaded["logger"] = { warn = function() end }
package.loaded["ui/uimanager"] = {
    scheduleIn = function() end,
    show = function() end,
    close = function() end,
}

local actions = {}
package.loaded["features/sui_quickactions"] = {
    register = function(d) actions[d.id] = d end,
    unregister = function(id) actions[id] = nil end,
}

local Config = {
    ICON = { library = "book" },
    effectiveMaxTabs = function() return 6 end,
    loadTabConfig = function() return persisted.simpleui_bar_tabs or {} end,
    saveTabConfig = function(t) persisted.simpleui_bar_tabs = t end,
    invalidateTabsCache = function() end,
}
package.loaded["infra/sui_config"] = Config

local disabled = {}
G_reader_settings = { readSetting = function(_, key, d) if key == "plugins_disabled" then return disabled end return d end }

local opds = {
    servers = {
        { title = "Project Gutenberg", url = "https://example.test/opds" },
        { title = "talebook", url = "https://roboggo.iepose.cn/opds/", username = "u", password = "p", sync = true },
    },
    flushes = 0,
    loads = 0,
}
function opds:loadSettings() self.loads = self.loads + 1 end
opds.settings = {
    saveSetting = function(_, key, value) assert(key == "servers"); opds.saved = value end,
    flush = function() opds.flushes = opds.flushes + 1 end,
}
function opds:onFlushSettings() self.settings:flush() self.updated = nil end
-- KOReader wraps plugin on* handlers in a callable sandbox table.
opds.onShowOPDSCatalog = setmetatable({}, {
    __call = function(_, self) self.opened = (self.opened or 0) + 1 end,
})
function opds:setupOPDSBrowser()
    self.setup = (self.setup or 0) + 1
    self.opds_browser = {
        updateCatalog = function(_, url) opds.opened_url = url end,
    }
end
package.loaded["ui/network/manager"] = {
    runWhenConnected = function(_, callback) callback() end,
}
package.loaded["pluginloader"] = {
    getPluginInstance = function(_, name)
        if name == "opds" and not disabled.opds then return opds end
    end,
}

local Q = require("features/sui_qiaomu")
local function tab_count(id)
    local n = 0
    for _, tab in ipairs(persisted.simpleui_bar_tabs) do if tab == id then n = n + 1 end end
    return n
end
local function boot(tabs)
    persisted.simpleui_bar_tabs = tabs
    Q.install({ ui = {} })
end

-- Existing installation: News is gone, OPDS takes its exact position.
boot({ "home", "qiaomu_news", "sui_settings", "homescreen", "history", "power" })
assert(actions.qiaomu_news == nil, "RSS action must be unregistered")
assert(actions.qiaomu_opds and type(actions.qiaomu_opds.execute) == "function")
assert(persisted.simpleui_bar_tabs[2] == "qiaomu_opds", "OPDS must replace the News tab")
assert(tab_count("qiaomu_news") == 0 and tab_count("qiaomu_opds") == 1)
boot(persisted.simpleui_bar_tabs)
assert(tab_count("qiaomu_opds") == 1, "migration must not duplicate the tab on restart")

-- Opening the entry seeds KOReader's OPDS catalog list without touching others.
assert(Q.getPort() == "19080", "default Talebook port must be in the URL")
actions.qiaomu_opds.execute()
assert(opds.opened == 1 and opds.loads == 1, "entry must use KOReader's native OPDS opener")
assert(opds.servers[2].title == "Project Gutenberg" and opds.servers[3].title == "talebook",
    "existing catalogs must survive")
assert(#opds.servers == 3)
assert(opds.servers[1].url == "http://192.168.1.119:19080/opds/")
assert(opds.saved == opds.servers and opds.flushes >= 1, "catalog list must be persisted")
assert(opds.servers[1].simpleui_opds == true)
assert(opds.servers[1].username == "u" and opds.servers[1].password == "p"
    and opds.servers[1].sync == true, "existing Talebook login must be inherited")

-- A different port updates the same catalog, never appends a duplicate.
assert(Q.setLibraryURL("http://192.168.1.119:8080/opds/", "u2", "p2"))
assert(Q.getPort() == "8080")
assert(#opds.servers == 3)
assert(opds.servers[1].url == "http://192.168.1.119:8080/opds/")
assert(opds.servers[1].username == "u2" and opds.servers[1].password == "p2",
    "user-entered credentials must be saved to the owned catalog")
assert(Q.setLibraryURL("ftp://192.168.1.119/opds/") == false)
assert(opds.servers[1].url == "http://192.168.1.119:8080/opds/", "invalid URL must not change the catalog")
assert(toasts[#toasts]:find("Invalid OPDS URL", 1, true))

-- Disabled OPDS plugin reports the blocker instead of crashing.
disabled.opds = true
actions.qiaomu_opds.execute()
assert(opds.opened == 1, "disabled plugin must not open a browser")
assert(toasts[#toasts]:find("OPDS is unavailable", 1, true))
disabled.opds = nil

-- Fresh default layout gets OPDS in the slot formerly used by News.
persisted = { simpleui_enabled = true }
boot({ "home", "sui_settings", "homescreen", "history", "power" })
assert(tab_count("qiaomu_opds") == 1 and tab_count("power") == 0)
assert(tab_count("qiaomu_weread") == 1)
boot(persisted.simpleui_bar_tabs)
assert(tab_count("qiaomu_opds") == 1, "fresh install must not duplicate OPDS")

-- A full custom bar without News is left alone after successful migration.
persisted.simpleui_qiaomu_opds_tab_v1 = nil
persisted.simpleui_bar_tabs = { "home", "homescreen", "history", "extra", "power", "sui_settings" }
boot(persisted.simpleui_bar_tabs)
assert(tab_count("qiaomu_opds") == 0 and #persisted.simpleui_bar_tabs == 6)
''')
print('PASS: News-to-OPDS migration, catalog seeding, custom port, duplicate prevention, disabled plugin, fresh defaults.')
