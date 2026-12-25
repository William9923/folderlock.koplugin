--[[--
Plugin that protect folders in KOReader with passwords via a lock registry saved in settings.
@module koplugin.FolderLock
--]]
--
--
local lfs = require("libs/libkoreader-lfs")
local util = require("util")
local LuaSettings = require("luasettings")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local DataStorage = require("datastorage")
local FileChooser = require("ui/widget/filechooser")
local FileManager = require("apps/filemanager/filemanager")
local FileManagerUtil = require("apps/filemanager/filemanagerutil")
local _ = require("gettext")

local FolderLockUpdater = require("util/folderlock_updater")
local FolderLockHasher = require("util/folderlock_hasher")
local FolderLockPreview = require("util/folderlock_preview")
local time = require("ui/time")

local _max_password_attempts = 3
local _password_cooldown = time.s(30)
local _is_filechooser_patched = false
local _is_filemanagerutil_patched = false
local _registry_name = "locks"
local _hide_locked_previews_setting = "hide_locked_previews"
-- FileManager recreates plugins while the class-level access patches keep the first instance alive.
local _password_attempts = {}

local _defaultOnDenied = function(message)
	UIManager:show(InfoMessage:new({
		text = message or _("Access Denied"),
		timeout = 2,
	}))
end

local FolderLock = WidgetContainer:extend({
	name = "folderlock",
	is_doc_only = false,
	settings_file = DataStorage:getSettingsDir() .. "/folderlock_registry.lua",
	settings = nil,
	registry = nil,
})

function FolderLock:init()
	self.hasher = FolderLockHasher
	self.hasher.initialize()
	self.password_attempts = _password_attempts
	self.loadLocksRegistry(self)
	self.hide_locked_previews = self.settings:readSetting(_hide_locked_previews_setting) == true
	if self.hide_locked_previews then
		local ok, installed = pcall(FolderLockPreview.install)
		self.preview_adapter_ready = ok and installed
		if not self.preview_adapter_ready then
			self.hide_locked_previews = false
			self.settings:saveSetting(_hide_locked_previews_setting, false)
			self.settings:flush()
			UIManager:show(InfoMessage:new({
				text = _("Locked preview hiding is unsupported by this KOReader version and was turned off."),
			}))
		end
	end

	self.ui.menu:registerToMainMenu(self)
	self.patchFileChooser(self)
	self.patchFileManagerUtil(self)

	self.registerFileDialogMenu(self)
end

-- Core logic
function FolderLock:loadLocksRegistry()
	self.settings = LuaSettings:open(self.settings_file)
	self.registry = self.settings:readSetting(_registry_name) or {}
end

function FolderLock:saveLocksRegistry()
	self.settings:saveSetting(_registry_name, self.registry)
	self.settings:flush()
end

local function valuesEqual(a, b)
	if type(a) ~= type(b) then
		return false
	end
	if type(a) ~= "table" then
		return a == b
	end
	for key, value in pairs(a) do
		if not valuesEqual(value, b[key]) then
			return false
		end
	end
	for key in pairs(b) do
		if a[key] == nil then
			return false
		end
	end
	return true
end

function FolderLock:migrateLegacyPassword(path, legacy, modern)
	if not modern then
		return false
	end
	self.registry[path] = modern
	local saved = pcall(self.saveLocksRegistry, self)
	local verified = false
	if saved then
		local ok, persisted = pcall(function()
			return LuaSettings:open(self.settings_file):readSetting(_registry_name)
		end)
		verified = ok and valuesEqual(persisted, self.registry)
	end
	if not verified then
		self.registry[path] = legacy
		self.settings:saveSetting(_registry_name, self.registry)
	end
	return verified
end

-- Generate path ancestor given real path, sorted from the deepest path
-- Input: normalized absolute path that start with root ("/") and not ending in last folder name without additional "/" suffix
--
-- Example:
--  - /a/b/c: {"/a/b/c", "/a/b", "/a", "/"}
--  - /a/b: {"/a/b", "/a", "/"}
local function generatePathAncestors(path)
	local ancestors = {}
	if not path or path == "" then
		return ancestors
	end

	while path ~= "/" and path ~= "" do
		table.insert(ancestors, path)
		local parent = path:match("^(.*)/[^/]+$")
		if parent == path or not parent then
			break
		end
		path = parent
	end

	if path == "/" or (#ancestors > 0 and ancestors[#ancestors] ~= "/") then
		table.insert(ancestors, "/")
	end

	return ancestors
end

-- Check if a lock exist in the folder for a path (file or folder)
-- Return the deepest locked folder absolute path
function FolderLock:checkFolderLock(path)
	local normalized = self.hasher.normalize(path)
	if not normalized then
		return nil
	end

	local ancestors = generatePathAncestors(normalized)
	for _, ancestor_path in ipairs(ancestors) do
		if self.registry[ancestor_path] then
			return ancestor_path
		end
	end

	return nil
end

-- Public query for other plugins; does not prompt or alter the lock state.
function FolderLock:isPathLocked(path)
	return self:checkFolderLock(path) ~= nil
end

-- Check if `current` path is inside (or equal to) `parent` locked folder
function FolderLock:isPathInside(current, parent)
	if not current or not parent then
		return false
	end
	-- add trailing slash to avoid false match on /a vs /abc
	local p = parent:match("/$") and parent or parent .. "/"
	local c = current:match("/$") and current or current .. "/"
	return c:sub(1, #p) == p
end

-- Retrieve key for unlocking the locked folder
function FolderLock:retrieveLockedFolderKey(locked_folder_path)
	return self.registry[locked_folder_path]
end

function FolderLock:getPasswordCooldown(locked_path)
	local state = self.password_attempts[locked_path]
	if not state or not state.cooldown_until then
		return 0
	end

	local remaining = state.cooldown_until - time.now()
	if remaining <= 0 then
		self.password_attempts[locked_path] = nil
		return 0
	end
	return math.ceil(time.to_s(remaining))
end

function FolderLock:recordFailedPasswordAttempt(locked_path)
	local state = self.password_attempts[locked_path] or { failures = 0 }
	state.failures = state.failures + 1
	if state.failures >= _max_password_attempts then
		state.failures = 0
		state.cooldown_until = time.now() + _password_cooldown
	end
	self.password_attempts[locked_path] = state
	return self:getPasswordCooldown(locked_path)
end

local function cooldownMessage(seconds)
	return string.format(_("Too many incorrect password attempts. Try again in %d seconds."), seconds)
end

--- If `path` is inside a locked tree, show a password dialog.
--- On correct password (or if already unlocked) call `on_allowed`.
--- On Cancel call `on_denied`.
function FolderLock:promptUnlockOrBlock(locked_path, on_allowed, on_denied)
	assert(on_allowed ~= nil, "on_allowed callback must exist")
	assert(on_denied ~= nil, "on_denied callback must exist")

	local remaining = self:getPasswordCooldown(locked_path)
	if remaining > 0 then
		on_denied(cooldownMessage(remaining))
		return
	end

	-- locked: show password dialog
	local dialog
	dialog = InputDialog:new({
		title = _("Folder Lock"),
		text_type = "password",
		input_hint = _("Enter password"),
		buttons = {
			{
				{
					text = _("Cancel"),
					id = "close",
					callback = function()
						UIManager:close(dialog)
						on_denied()
					end,
				},
				{
					text = _("Enter"),
					is_enter_default = true,
					callback = function()
						local remaining = self:getPasswordCooldown(locked_path)
						if remaining > 0 then
							UIManager:close(dialog)
							on_denied(cooldownMessage(remaining))
							return
						end

						local input = dialog:getInputText()
						local stored = self:retrieveLockedFolderKey(locked_path)
						if not stored then
							UIManager:close(dialog)
							on_denied()
							return
						end

						local verified = self.hasher.verify(input, stored)
						if verified == nil then
							UIManager:close(dialog)
							on_denied(_("This lock needs KOReader crypto support. Update KOReader and try again."))
							return
						end

						if verified then
							if type(stored) == "string" and self.hasher.canGenerateModern() then
								pcall(function()
									self:migrateLegacyPassword(locked_path, stored, self.hasher.hash(input))
								end)
							end
							self.password_attempts[locked_path] = nil
							UIManager:close(dialog)
							on_allowed()
							return
						end

						remaining = self:recordFailedPasswordAttempt(locked_path)
						if remaining > 0 then
							UIManager:close(dialog)
							on_denied(cooldownMessage(remaining))
							return
						end

						UIManager:show(InfoMessage:new({
							text = _("Incorrect password"),
							timeout = 2,
						}))
						dialog:onClose()
						UIManager:show(dialog)
						dialog:onShowKeyboard()
					end,
				},
			},
		},
	})
	UIManager:show(dialog)
	dialog:onShowKeyboard()
end

function FolderLock:removeLock(path)
	if self.registry == nil then
		self:loadLocksRegistry()
	end
	if not self.registry[path] then
		return false
	end
	self.registry[path] = nil
	self:saveLocksRegistry()
	return true
end
function FolderLock:addLock(path, raw_pwd)
	local ok, password_verifier = pcall(self.hasher.hash, raw_pwd)
	if not ok or not password_verifier then
		return false
	end
	return self:setLock(path, password_verifier)
end

function FolderLock:setLock(path, pwd)
	local normalized = self.hasher.normalize(path)
	if not normalized or not pwd then
		return false
	end
	if self.registry == nil then
		self:loadLocksRegistry()
	end

	self.registry[normalized] = pwd
	self:saveLocksRegistry()
	return true
end

-- Patching FileChooser.changeToPath
function FolderLock:patchFileChooser()
	if _is_filechooser_patched then
		return
	end

	do
		local orig_changeToPath = FileChooser.changeToPath

		FileChooser.changeToPath = function(self_fc, path, focused_path)

			local real_path = self.hasher.normalize(path)
			local locked_path = self:checkFolderLock(real_path)

			if locked_path ~= nil then
				self:promptUnlockOrBlock(locked_path, function()
					orig_changeToPath(self_fc, path, focused_path)
				end, _defaultOnDenied)
			else
				orig_changeToPath(self_fc, path, focused_path)
			end
		end

		_is_filechooser_patched = true
	end
end

-- Patching FileManagerUtil:openFile
function FolderLock:patchFileManagerUtil()
	if _is_filemanagerutil_patched then
		return
	end

	do
		local orig_openFile = FileManagerUtil.openFile

		FileManagerUtil.openFile = function(ui, file, caller_pre_callback, no_dialog)
			local path, filename = util.splitFilePathName(file)
			local real_path = self.hasher.normalize(path)
			local locked_path = self:checkFolderLock(real_path)

			-- only prompt if approaching the locked folder from outside
			if locked_path ~= nil and not self:isPathInside(ui.file_chooser.path, locked_path) then
				self:promptUnlockOrBlock(locked_path, function()
					orig_openFile(ui, file, caller_pre_callback, no_dialog)
				end, _defaultOnDenied)
			else
				orig_openFile(ui, file, caller_pre_callback, no_dialog)
			end
		end

		_is_filemanagerutil_patched = true
	end
end

-- MENU related
function FolderLock:getSubMenuItems()
	return {
		{
			text = _("About"),
			callback = function()
				local storage_info
				if self.hasher.canGenerateModern() then
					storage_info = _("New locks use PBKDF2-HMAC-SHA1 with salts from /dev/urandom. Legacy locks upgrade after successful access.")
				elseif self.hasher.hasCrypto() then
					storage_info = _("Secure random bytes are unavailable; new locks use legacy DJB2. Existing PBKDF2 locks can still be verified.")
				else
					storage_info = _("KOReader crypto is unavailable; new locks use legacy DJB2.")
				end
				UIManager:show(InfoMessage:new({
					text = _("Protect folders in KOReader with passwords") .. "\n\n" .. storage_info,
				}))
			end,
		},
		{
			text = _("Manage locked folders"),
			sub_item_table_func = function()
				return self:getLockedFolderMenuItems()
			end,
		},
		{
			text = _("Hide previews for locked folders"),
			help_text = _("Applies to Folder Lock's KOReader lists only. A restart is required after changing this setting."),
			checked_func = function()
				return self.hide_locked_previews
			end,
			callback = function()
				self.hide_locked_previews = not self.hide_locked_previews
				self.settings:saveSetting(_hide_locked_previews_setting, self.hide_locked_previews)
				self.settings:flush()
				UIManager:askForRestart()
			end,
		},
		-- TODO: setup menu
		-- 1. setting up master password
		-- 2. opening menu for managing all folder locks

		-- Version submenu
		table.unpack(FolderLockUpdater.addSubMenu()),
	}
end

-- Return explicit locks only; inherited protection is derived from these entries.
function FolderLock:getLockedFolderMenuItems()
	local paths = {}
	for path in pairs(self.registry or {}) do
		table.insert(paths, path)
	end
	table.sort(paths)

	if #paths == 0 then
		return { { text = _("No locked folders"), enabled = false } }
	end

	local items = {}
	for _, path in ipairs(paths) do
		table.insert(items, {
			text = path,
			keep_menu_open = true,
			callback = function(touchmenu_instance)
				self:promptUnlockFolderDialog(path, function()
					touchmenu_instance.item_table = self:getLockedFolderMenuItems()
					touchmenu_instance.page = 1
					touchmenu_instance:updateItems()
				end)
			end,
		})
	end
	return items
end

-- Lock Management logic
function FolderLock:promptLockFolderDialog(path, on_success)
	assert(on_success ~= nil, "on_success callback must exist")

	local pw_dialog
	pw_dialog = InputDialog:new({
		title = _("Lock folder"),
		description = path,
		text_type = "password",
		input_hint = _("Enter password"),
		buttons = {
			{
				{
					text = _("Cancel"),
					id = "close",
					callback = function()
						UIManager:close(pw_dialog)
					end,
				},
				{
					text = _("Next"),
					is_enter_default = true,
					callback = function()
						local pw1 = pw_dialog:getInputText()
						if pw1 == "" then
							UIManager:show(InfoMessage:new({
								text = _("Password cannot be empty"),
								timeout = 2,
							}))
							return
						end
						UIManager:close(pw_dialog)

						local confirm_dialog
						confirm_dialog = InputDialog:new({
							title = _("Confirm password"),
							text_type = "password",
							input_hint = _("Re-enter password"),
							buttons = {
								{
									{
										text = _("Cancel"),
										id = "close",
										callback = function()
											UIManager:close(confirm_dialog)
										end,
									},
									{
										text = _("Lock"),
										is_enter_default = true,
										callback = function()
											local pw2 = confirm_dialog:getInputText()
											if pw1 ~= pw2 then
												UIManager:show(InfoMessage:new({
													text = _("Password does not match"),
													timeout = 2,
												}))
												UIManager:close(confirm_dialog)
												return
											end
											UIManager:close(confirm_dialog)
											local ok = self:addLock(path, pw1)
											if not ok then
												UIManager:show(InfoMessage:new({
													text = _("Failed to lock folder"),
													timeout = 2,
												}))
												return
											end

											on_success()

											UIManager:show(InfoMessage:new({
												text = _("Folder locked"),
												timeout = 2,
											}))
										end,
									},
								},
							},
						})
						UIManager:show(confirm_dialog)
						confirm_dialog:onShowKeyboard()
					end,
				},
			},
		},
	})
	UIManager:show(pw_dialog)
	pw_dialog:onShowKeyboard()
end

function FolderLock:promptUnlockFolderDialog(path, on_success)
	assert(on_success ~= nil, "on_success callback must exist")

	local remaining = self:getPasswordCooldown(path)
	if remaining > 0 then
		_defaultOnDenied(cooldownMessage(remaining))
		return
	end

	local unlock_dialog
	unlock_dialog = InputDialog:new({
		title = _("Unlock folder"),
		description = path,
		text_type = "password",
		input_hint = _("Enter current password"),
		buttons = {
			{
				{
					text = _("Cancel"),
					id = "close",
					callback = function()
						UIManager:close(unlock_dialog)
					end,
				},
				{
					text = _("Unlock"),
					is_enter_default = true,
					callback = function()
						local remaining = self:getPasswordCooldown(path)
						if remaining > 0 then
							UIManager:close(unlock_dialog)
							_defaultOnDenied(cooldownMessage(remaining))
							return
						end

						local input = unlock_dialog:getInputText()
						local stored = self:retrieveLockedFolderKey(path)
						local verified = false
						if stored then
							verified = self.hasher.verify(input, stored)
						end
						if verified == nil then
							UIManager:close(unlock_dialog)
							_defaultOnDenied(_("This lock needs KOReader crypto support. Update KOReader and try again."))
							return
						end
						if not verified then
							remaining = self:recordFailedPasswordAttempt(path)
							if remaining > 0 then
								UIManager:close(unlock_dialog)
								_defaultOnDenied(cooldownMessage(remaining))
								return
							end
							UIManager:show(InfoMessage:new({
								text = _("Incorrect password"),
								timeout = 2,
							}))
							return
						end
						self.password_attempts[path] = nil
						UIManager:close(unlock_dialog)
						local ok = self:removeLock(path)
						if not ok then
							UIManager:show(InfoMessage:new({
								text = _("Failed to remove lock"),
								timeout = 2,
							}))
							return
						end
						on_success()
						UIManager:show(InfoMessage:new({
							text = _("Folder lock removed"),
							timeout = 2,
						}))
					end,
				},
			},
		},
	})
	UIManager:show(unlock_dialog)
	unlock_dialog:onShowKeyboard()
end

function FolderLock:registerFileDialogMenu()
	FileManager.addFileDialogButtons(self.ui, "folderlock", function(file, is_file)
		local is_directory = lfs.attributes(file, "mode") == "directory"
		if is_file or not is_directory then
			return nil
		end

		local normalizedPath = self.hasher.normalize(file)
		if self.registry == nil then
			return
		end

		if self.registry[normalizedPath] then
			return {
				{
					text = _("Remove Lock"),
					callback = function()
						self:promptUnlockFolderDialog(normalizedPath, function()
							UIManager:close(self.ui.file_chooser.file_dialog)
							self.ui.file_chooser:refreshPath()
						end)
					end,
				},
			}
		else
			return {
				{
					text = _("Lock folder"),
					callback = function()
						self:promptLockFolderDialog(normalizedPath, function()
							UIManager:close(self.ui.file_chooser.file_dialog)
							self.ui.file_chooser:refreshPath()
						end)
					end,
				},
			}
		end
	end)
end

function FolderLock:addToMainMenu(menu_items)
	menu_items.folder_lock = {
		text = _("Folder Lock"),
		-- in which menu this should be appended
		sorting_hint = "more_tools",
		-- what submenu to show
		sub_item_table_func = function()
			return self:getSubMenuItems()
		end,
	}
end

return FolderLock
