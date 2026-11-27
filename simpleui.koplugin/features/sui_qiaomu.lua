-- Copyright (c) 2026 向阳乔木. GPL-3.0-or-later.
local Settings = require("infra/sui_store")
local Config = require("infra/sui_config")
local QA = require("features/sui_quickactions")
local _ = require("infra/sui_i18n").translate
local UI = require("infra/sui_core")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local M = {}

local WEREAD_ACTION = "qiaomu_weread"
local NEWS_ACTION = "qiaomu_news"
local OPDS_ACTION = "qiaomu_opds"
local URL_KEY = "simpleui_qiaomu_opds_url"
-- Default points at the author's Talebook. The port is part of the URL and is
-- fully editable from Tools → Simple UI → OPDS library.
local DEFAULT_URL = "http://192.168.1.119:19080/opds/"
local pending_auth = nil

function M.wereadAvailable()
    local disabled = G_reader_settings:readSetting("plugins_disabled", {})
    if disabled.weread then return false end
    local dir = require("infra/sui_paths").getPluginDir()
    local plugins = dir:gsub("[^/]+/$", "")
    return require("libs/libkoreader-lfs").attributes(
        plugins .. "weread.koplugin/main.lua", "mode") == "file"
end

function M.validURL(url)
    return type(url) == "string"
        and url:match("^https?://[^%s/]+/?.*$") ~= nil
end

function M.getLibrary()
    local url = Settings:get(URL_KEY)
    if not M.validURL(url) then url = DEFAULT_URL end
    return { title = _("My OPDS library"), url = url }
end

function M.getPort()
    return M.getLibrary().url:match("^https?://[^/:]+:(%d+)")
end

function M.opdsInstance()
    local disabled = G_reader_settings
        and G_reader_settings:readSetting("plugins_disabled", {}) or {}
    if type(disabled) == "table" and disabled.opds then return nil end
    local ok_loader, Loader = pcall(require, "pluginloader")
    local inst = ok_loader and Loader and Loader.getPluginInstance
        and Loader:getPluginInstance("opds")
    if not inst then
        local FM = package.loaded["apps/filemanager/filemanager"]
        inst = FM and FM.instance and FM.instance.opds
    end
    return inst
end

-- Read the login already stored on the owned OPDS catalog. Never printed.
function M.getStoredAuth()
    local opds = M.opdsInstance()
    if opds then
        pcall(function()
            if type(opds.loadSettings) == "function" then opds:loadSettings() end
        end)
    end
    if opds and type(opds.servers) == "table" then
        for _, server in ipairs(opds.servers) do
            if type(server) == "table" and server.simpleui_opds then
                return {
                    username = type(server.username) == "string" and server.username or "",
                    password = type(server.password) == "string" and server.password or "",
                }
            end
        end
    end
    return { username = "", password = "" }
end

-- Add one catalog to KOReader's own OPDS settings. Never remove or rewrite the
-- user's other catalogs. `simpleui_opds` marks the entry we own, so changing
-- the port/URL in SimpleUI updates that same entry instead of adding another.
function M.syncLibrary(inst)
    if not inst then return false end
    local ok = pcall(function()
        if type(inst.loadSettings) == "function" then inst:loadSettings() end
    end)
    if not ok or type(inst.servers) ~= "table" then return false end

    local library = M.getLibrary()
    local owned = nil
    local by_url = nil
    local login = nil
    local function hostOf(url)
        local host = type(url) == "string" and url:match("^https?://([^/]+)") or nil
        host = host and (host:match("^([^:]+)") or host)
        return host and host:lower() or nil
    end
    local function sameTalebook(a, b)
        local ha, hb = hostOf(a), hostOf(b)
        if ha and hb and ha == hb then return true end
        local function isAlias(h)
            return h and (h:find("roboggo", 1, true) or h:find("192%.168%.1%.119", 1, true))
        end
        return isAlias(ha) and isAlias(hb)
    end
    for _, server in ipairs(inst.servers) do
        if type(server) == "table" then
            if server.simpleui_opds then owned = server end
            if server.url == library.url then by_url = server end
            if not login and (sameTalebook(server.url, library.url)
                    or (type(server.title) == "string"
                        and server.title:lower():find("talebook", 1, true))) then
                login = server
            end
        end
    end
    local function inheritLogin(target)
        if not login then return end
        for _, key in ipairs({ "username", "password", "raw_names", "sync", "download_dir" }) do
            if target[key] == nil and login[key] ~= nil then target[key] = login[key] end
        end
    end
    local target = owned or by_url
    if target then
        target.simpleui_opds = true
        target.url = library.url
        if not target.title or target.title == "" then target.title = library.title end
        inheritLogin(target)
    else
        local entry = {
            title = library.title,
            url = library.url,
            simpleui_opds = true,
        }
        inheritLogin(entry)
        target = entry
    end
    if pending_auth and target then
        target.username = pending_auth.username ~= "" and pending_auth.username or nil
        target.password = pending_auth.password ~= "" and pending_auth.password or nil
    end
    -- Put our catalog first so it is the obvious first tap in the native list.
    for i, server in ipairs(inst.servers) do
        if server == target then
            table.remove(inst.servers, i)
            break
        end
    end
    table.insert(inst.servers, 1, target)

    local function save()
        if inst.settings and type(inst.settings.saveSetting) == "function" then
            inst.settings:saveSetting("servers", inst.servers)
        end
        inst.updated = true
        if type(inst.onFlushSettings) == "function" then
            inst:onFlushSettings()
        elseif inst.settings and type(inst.settings.flush) == "function" then
            inst.settings:flush()
            inst.updated = nil
        end
    end
    if not pcall(save) then
        logger.warn("simpleui opds: could not persist the catalog list")
        return false
    end
    pending_auth = nil
    return true
end

function M.openLibrary()
    local opds = M.opdsInstance()
    if not opds then
        UI.Notify.toast(_("OPDS is unavailable. Enable KOReader's OPDS plugin and restart."))
        return
    end
    local ok, err = pcall(function()
        M.syncLibrary(opds)
        -- Use KOReader's own entry point. The direct updateCatalog() path
        -- depended on OPDSBrowser internals and could fail on some builds.
        -- KOReader wraps plugin on* handlers in a callable sandbox object,
        -- so type(...) is "table" on device. Only check that it exists.
        if not opds.onShowOPDSCatalog then
            error("OPDS plugin has no catalog action")
        end
        opds:onShowOPDSCatalog()
    end)
    if not ok then
        logger.warn("simpleui opds: open failed:", tostring(err))
        UI.Notify.toast(_("Could not open the OPDS catalog."))
    end
end

function M.setLibraryURL(url, username, password)
    url = type(url) == "string" and url:gsub("^%s+", ""):gsub("%s+$", "") or ""
    if not M.validURL(url) then
        UI.Notify.toast(_("Invalid OPDS URL. Include http:// or https:// and the port if needed."))
        return false
    end
    Settings:set(URL_KEY, url)
    if username ~= nil or password ~= nil then
        pending_auth = {
            username = type(username) == "string" and username or "",
            password = type(password) == "string" and password or "",
        }
    end
    local opds = M.opdsInstance()
    if opds then M.syncLibrary(opds) end
    return true
end

-- URL, username and password in one sheet. Credentials stay in KOReader's
-- OPDS settings; SimpleUI never prints or exports them.
function M.configureLibrary()
    local Dialogs = require("features/dialogs/sui_dialogs")
    local library = M.getLibrary()
    local auth = M.getStoredAuth()
    Dialogs.form{
        title = _("OPDS library"),
        description = _("Enter the full URL, including the port. Leave login blank for a public catalog."),
        fields = {
            { label = _("URL"), value = library.url, hint = DEFAULT_URL },
            { label = _("Username"), value = auth.username, hint = _("Optional") },
            { label = _("Password"), value = auth.password, hint = _("Optional"), input_type = "password" },
        },
        ok_text = _("Save"),
        cancel_text = _("Cancel"),
        validate = function(values)
            if not M.validURL(values[1]) then
                return _("Invalid OPDS URL. Include http:// or https:// and the port if needed.")
            end
        end,
        on_submit = function(values)
            if M.setLibraryURL(values[1], values[2], values[3]) then
                UI.Notify.toast(_("OPDS library saved."), 3)
            end
        end,
    }
end

function M.install(plugin)
    -- The RSS position is now the OPDS library entry. Keep the news feature
    -- code on disk for rollback, but remove its action and navbar tab.
    QA.unregister(NEWS_ACTION)
    QA.register{
        id = OPDS_ACTION, label = _("OPDS"),
        icon = Config.ICON.library,
        is_in_place = true, is_async_in_place = true,
        execute = function() M.openLibrary() end,
    }
    if not Settings:isTrue("simpleui_qiaomu_defaults_v1") then
        Settings:set("simpleui_topbar_swipe_indicator", false)
        Settings:set("simpleui_qiaomu_defaults_v1", true)
    end
    if M.wereadAvailable() then
        QA.register{
            id = WEREAD_ACTION,
            label = _("WeRead"),
            icon = Config.ICON.library,
            is_in_place = true,
            is_async_in_place = true,
            execute = function()
                local FM = package.loaded["apps/filemanager/filemanager"]
                local fm = FM and FM.instance
                local inst = fm and fm.weread or plugin.ui.weread
                if not inst then
                    local ok, Loader = pcall(require, "pluginloader")
                    if ok then inst = Loader:getPluginInstance("weread") end
                end
                if inst and type(inst.openBookshelf) == "function" then
                    inst:openBookshelf()
                elseif inst and type(inst.launch) == "function" then
                    inst:launch()
                else
                    UI.Notify.toast(_("WeRead is not available. Enable its plugin and restart KOReader."))
                end
            end,
        }
        -- .1/.2 could prune the tab on restart but retain the "added" flag.
        -- Repair that state once; later manual navbar choices stay respected.
        if not Settings:isTrue("simpleui_qiaomu_weread_tab_added")
                or not Settings:isTrue("simpleui_qiaomu_weread_tab_migrated_v2")
                or Settings:isTrue("simpleui_qiaomu_weread_tab_suspended") then
            local tabs = {}
            local found = false
            for _i, id in ipairs(Config.loadTabConfig()) do
                tabs[#tabs + 1] = id
                if id == WEREAD_ACTION then found = true end
            end
            if not found and #tabs < Config.effectiveMaxTabs() then
                table.insert(tabs, math.max(2, #tabs), WEREAD_ACTION)
                Config.saveTabConfig(tabs)
                found = true
            end
            if found then
                Settings:set("simpleui_qiaomu_weread_tab_added", true)
                Settings:set("simpleui_qiaomu_weread_tab_suspended", false)
            end
            Settings:set("simpleui_qiaomu_weread_tab_migrated_v2", true)
        end
    else
        QA.unregister(WEREAD_ACTION)
        local tabs = Settings:get("simpleui_bar_tabs")
        if type(tabs) == "table" then
            local kept = {}
            for _i, id in ipairs(tabs) do if id ~= WEREAD_ACTION then kept[#kept + 1] = id end end
            if #kept ~= #tabs then
                Config.saveTabConfig(kept)
                Settings:set("simpleui_qiaomu_weread_tab_suspended", true)
            end
        end
    end

    -- Move the News tab to OPDS once. A user who deliberately removed the tab
    -- keeps their custom bar; a fresh install gets OPDS in the same slot.
    if not Settings:isTrue("simpleui_qiaomu_opds_tab_v1") then
        local tabs, has_opds = {}, false
        local stock = { home=true, sui_settings=true, homescreen=true,
            history=true, power=true, qiaomu_weread=true }
        local seen, stock_layout = {}, true
        for _, id in ipairs(Config.loadTabConfig()) do
            if id == OPDS_ACTION then has_opds = true end
            if not stock[id] or seen[id] then stock_layout = false end
            seen[id] = true
        end
        stock_layout = stock_layout and seen.home and seen.sui_settings
            and seen.homescreen and seen.history and seen.power
        for _, id in ipairs(Config.loadTabConfig()) do
            if id == NEWS_ACTION then
                -- Preserve its position; News itself is no longer offered.
                if not has_opds then
                    tabs[#tabs + 1] = OPDS_ACTION
                    has_opds = true
                end
            elseif id == "favorites" or (stock_layout and id == "power") then
                if not has_opds then
                    tabs[#tabs + 1] = OPDS_ACTION
                    has_opds = true
                end
            else
                tabs[#tabs + 1] = id
            end
        end
        if not has_opds and #tabs < Config.effectiveMaxTabs() then
            table.insert(tabs, math.max(2, #tabs), OPDS_ACTION)
            has_opds = true
        end
        Config.saveTabConfig(tabs)
        if has_opds then
            Settings:set("simpleui_qiaomu_news_tab_v1", true)
            Settings:set("simpleui_qiaomu_news_tab_v2", true)
            Settings:set("simpleui_qiaomu_opds_tab_v1", true)
        end
    end
    Config.invalidateTabsCache()
    require("ui/uimanager"):scheduleIn(0, function()
        local FM = package.loaded["apps/filemanager/filemanager"]
        if FM and FM.instance then
            require("features/library/sui_hidden_books").registerHoldAction(FM.instance)
        end
        -- Seed the catalog at startup too, so it is visible in KOReader's
        -- native OPDS menu even before the SimpleUI entry is tapped.
        local opds = M.opdsInstance()
        if opds then M.syncLibrary(opds) end
    end)
end

return M
