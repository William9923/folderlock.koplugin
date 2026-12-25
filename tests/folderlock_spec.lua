describe("FolderLock plugin", function()
	local DataStorage, FileManager, Screen, UIManager, lfs, ffiUtil, LuaSettings, makePath, Time
	local test_root, open_dir, locked_dir, locked_sub_dir, registry_file
	local fm
	local read_history_before
	local read_collection_before
	local search_results_before
	local test_idx = 0

	local orig_FileChooser_changeToPath

	local function create_dir(path)
		makePath(path)
		assert.is_not_nil(lfs.attributes(path, "mode"), "failed to create dir: " .. path)
	end

	local function remove_tree(path)
		local mode = lfs.attributes(path, "mode")
		if mode == "directory" then
			for entry in lfs.dir(path) do
				if entry ~= "." and entry ~= ".." then
					remove_tree(path .. "/" .. entry)
				end
			end
			lfs.rmdir(path)
		elseif mode == "file" then
			os.remove(path)
		end
	end

	local function cleanup_registry()
		os.remove(registry_file)
	end

	local function seed_registry(entries)
		cleanup_registry()
		local reg = LuaSettings:open(registry_file)
		reg:saveSetting("locks", entries or {})
		reg:flush()
	end

	local function seed_preview_setting(enabled)
		local settings = LuaSettings:open(registry_file)
		settings:saveSetting("hide_locked_previews", enabled)
		settings:flush()
	end

	local function djb2_hash(str)
		local bit = require("bit")
		local hash = 5381
		for i = 1, #str do
			hash = bit.bxor(hash * 33 + str:byte(i), 0xFFFFFFFF)
		end
		return tostring(hash)
	end

	local function reset_global_plugin_state()
		local FileChooser = require("ui/widget/filechooser")
		if not orig_FileChooser_changeToPath then
			orig_FileChooser_changeToPath = FileChooser.changeToPath
		else
			FileChooser.changeToPath = orig_FileChooser_changeToPath
		end

		local PluginLoader = require("pluginloader")
		PluginLoader.enabled_plugins = {}
		PluginLoader.disabled_plugins = {}
		PluginLoader.loaded_plugins = {}

		load_plugin("folderlock.koplugin")
	end

	local function create_filemanager(root_path)
		fm = FileManager:new({
			dimen = Screen:getSize(),
			root_path = root_path,
		})
		UIManager:show(fm)
		fastforward_ui_events()
		assert.is_not_nil(fm.file_chooser, "file_chooser should exist")
		return fm
	end

	local function find_password_dialog()
		for widget in UIManager:topdown_widgets_iter() do
			if
				type(widget) == "table"
				and type(widget.getInputText) == "function"
				and type(widget.setInputText) == "function"
				and widget.text_type == "password"
			then
				return widget
			end
		end
		return nil
	end

	local function find_info_message_containing(text)
		for widget in UIManager:topdown_widgets_iter() do
			if type(widget) == "table" and type(widget.text) == "string" and widget.text:find(text, 1, true) then
				return widget
			end
		end
		return nil
	end

	local function get_manage_locked_folders_item()
		local plugin = require("pluginloader"):getPluginInstance("folderlock")
		for _, item in ipairs(plugin:getSubMenuItems()) do
			if item.text == "Manage locked folders" then
				return item
			end
		end
	end

	local function get_hide_previews_item(plugin)
		for _, item in ipairs(plugin:getSubMenuItems()) do
			if item.text == "Hide previews for locked folders" then
				return item
			end
		end
	end

	setup(function()
		require("commonrequire")
		DataStorage = require("datastorage")
		FileManager = require("apps/filemanager/filemanager")
		Screen = require("device").screen
		UIManager = require("ui/uimanager")
		lfs = require("libs/libkoreader-lfs")
		ffiUtil = require("ffi/util")
		LuaSettings = require("luasettings")
		Time = require("ui/time")
		makePath = require("util").makePath

		registry_file = DataStorage:getSettingsDir() .. "/folderlock_registry.lua"
	end)

	before_each(function()
		test_idx = test_idx + 1
		test_root = DataStorage:getDataDir() .. "/folderlock_test_" .. tostring(test_idx)
		open_dir = test_root .. "/open"
		locked_dir = test_root .. "/locked"
		locked_sub_dir = locked_dir .. "/sub"

		create_dir(open_dir)
		create_dir(locked_sub_dir)

		reset_global_plugin_state()
		seed_registry({})
	end)

	after_each(function()
		if read_history_before then
			require("readhistory").hist = read_history_before
			read_history_before = nil
		end
		if read_collection_before then
			local collections = require("readcollection")
			collections.coll = read_collection_before.coll
			collections.coll_settings = read_collection_before.coll_settings
			read_collection_before = nil
		end
		if search_results_before then
			local FileSearcher = require("apps/filemanager/filemanagerfilesearcher")
			FileSearcher.search_results = search_results_before.results
			FileSearcher.search_string = search_results_before.search_string
			search_results_before = nil
		end
		if fm then
			fm:onClose()
			fm = nil
		end
		UIManager:quit()

		cleanup_registry()
		remove_tree(test_root)

		-- Always restore class-level patch target so tests don't leak state.
		local FileChooser = require("ui/widget/filechooser")
		if orig_FileChooser_changeToPath then
			FileChooser.changeToPath = orig_FileChooser_changeToPath
		end

		disable_plugins()
	end)

	it("creates deterministic directory fixtures", function()
		assert.are.equal("directory", lfs.attributes(open_dir, "mode"))
		assert.are.equal("directory", lfs.attributes(locked_dir, "mode"))
		assert.are.equal("directory", lfs.attributes(locked_sub_dir, "mode"))
	end)

	it("seeds and cleans registry deterministically", function()
		local entries = {
			[locked_dir] = djb2_hash("seed"),
		}
		seed_registry(entries)

		local reg = LuaSettings:open(registry_file)
		local locks = reg:readSetting("locks") or {}
		assert.are.same(entries, locks)

		cleanup_registry()
		assert.is_nil(lfs.attributes(registry_file, "mode"))
	end)

	it("public path-lock query includes inherited locks without matching sibling paths", function()
		local normalized_lock = ffiUtil.realpath(locked_dir) or locked_dir
		seed_registry({ [normalized_lock] = djb2_hash("secret123") })
		create_filemanager(test_root)

		local plugin = require("pluginloader"):getPluginInstance("folderlock")
		assert.are.equal(plugin, fm.folderlock)
		assert.is_true(plugin:isPathLocked(normalized_lock))
		assert.is_true(plugin:isPathLocked(normalized_lock .. "/book.epub"))
		assert.is_false(plugin:isPathLocked(open_dir))
		assert.is_false(plugin:isPathLocked(normalized_lock .. "-sibling"))
	end)

	it("smoke: patches FileChooser.changeToPath on plugin init", function()
		local FileChooser = require("ui/widget/filechooser")
		local before_patch = FileChooser.changeToPath

		create_filemanager(open_dir)

		local after_patch = require("ui/widget/filechooser").changeToPath
		assert.are_not.equal(before_patch, after_patch)
	end)

	it("smoke: unlocked navigation succeeds via patched changeToPath", function()
		create_filemanager(open_dir)

		fm.file_chooser:changeToPath(locked_sub_dir)
		local expected = ffiUtil.realpath(locked_sub_dir) or locked_sub_dir
		local actual = ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path
		assert.are.equal(expected, actual)
	end)

	it("About reports the active password-storage mode", function()
		create_filemanager(test_root)
		local plugin = require("pluginloader"):getPluginInstance("folderlock")
		plugin:getSubMenuItems()[1].callback()
		fastforward_ui_events()
		local info = find_info_message_containing("Protect folders")
		assert.is_not_nil(info)
		if plugin.hasher.canGenerateModern() then
			assert.is_truthy(info.text:find("/dev/urandom", 1, true))
		else
			assert.is_truthy(info.text:find("legacy DJB2", 1, true))
		end
		UIManager:close(info)
	end)

	it("scenario: unlocked navigation is unaffected even when another folder is locked", function()
		seed_registry({
			[ffiUtil.realpath(locked_dir) or locked_dir] = djb2_hash("secret123"),
		})

		create_filemanager(test_root)

		fm.file_chooser:changeToPath(open_dir)
		local expected = ffiUtil.realpath(open_dir) or open_dir
		local actual = ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path
		assert.are.equal(expected, actual)
	end)

	it("scenario: locked navigation shows password prompt and keeps current path", function()
		seed_registry({
			[ffiUtil.realpath(locked_dir) or locked_dir] = djb2_hash("secret123"),
		})

		create_filemanager(test_root)

		local before = ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path

		-- Try entering a locked folder
		fm.file_chooser:changeToPath(locked_dir)
		fastforward_ui_events()

		-- Path should remain unchanged until successful unlock
		local after = ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path
		assert.are.equal(before, after)

		-- Verify a password dialog is shown
		local dialog = find_password_dialog()
		assert.is_not_nil(dialog, "password InputDialog should be visible for locked folder")

		-- Cleanup shown dialog to avoid leaking UI state across tests
		UIManager:close(dialog)
	end)

	it("scenario: wrong password keeps lock and path unchanged", function()
		local password = "secret123"
		seed_registry({
			[ffiUtil.realpath(locked_dir) or locked_dir] = djb2_hash(password),
		})

		create_filemanager(test_root)

		-- Trigger lock prompt
		fm.file_chooser:changeToPath(locked_dir)
		fastforward_ui_events()

		local before = ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path
		local dialog = find_password_dialog()
		assert.is_not_nil(dialog, "password dialog should appear on locked navigation")

		local unlock_cb = dialog.buttons
			and dialog.buttons[1]
			and dialog.buttons[1][2]
			and dialog.buttons[1][2].callback
		assert.is_not_nil(unlock_cb, "unlock callback should be available")

		-- Wrong password: path must remain unchanged, dialog should remain available
		dialog:setInputText("wrong-password")
		unlock_cb()
		fastforward_ui_events()

		local after_wrong = ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path
		assert.are.equal(before, after_wrong)

		local still_visible = find_password_dialog()
		assert.is_not_nil(still_visible, "password dialog should still be visible after wrong password")

		-- Cleanup dialog to avoid UI state leakage
		UIManager:close(still_visible)
	end)

	it("scenario: correct password unlocks and navigates to locked path", function()
		local password = "secret123"
		seed_registry({
			[ffiUtil.realpath(locked_dir) or locked_dir] = djb2_hash(password),
		})

		create_filemanager(test_root)

		-- Trigger lock prompt
		fm.file_chooser:changeToPath(locked_dir)
		fastforward_ui_events()

		local dialog = find_password_dialog()
		assert.is_not_nil(dialog, "password dialog should appear on locked navigation")

		local unlock_cb = dialog.buttons
			and dialog.buttons[1]
			and dialog.buttons[1][2]
			and dialog.buttons[1][2].callback
		assert.is_not_nil(unlock_cb, "unlock callback should be available")

		-- Correct password: navigation should proceed to locked_dir
		dialog:setInputText(password)
		unlock_cb()
		fastforward_ui_events()

		local expected = ffiUtil.realpath(locked_dir) or locked_dir
		local after_correct = ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path
		assert.are.equal(expected, after_correct)

		local plugin = require("pluginloader"):getPluginInstance("folderlock")
		if plugin.hasher.canGenerateModern() then
			assert.are.equal("pbkdf2-hmac-sha1", plugin.registry[expected].algorithm)
			local persisted = LuaSettings:open(registry_file):readSetting("locks")
			assert.are.same(plugin.registry, persisted, "modern verifier should be persisted")
		else
			assert.are.equal(djb2_hash(password), plugin.registry[expected])
		end

		local leftover_dialog = find_password_dialog()
		if leftover_dialog then
			UIManager:close(leftover_dialog)
		end
	end)

	it("keeps access working and retries legacy migration after a failed save", function()
		local password = "secret123"
		local locked_path = ffiUtil.realpath(locked_dir) or locked_dir
		local legacy = djb2_hash(password)
		seed_registry({ [locked_path] = legacy })
		create_filemanager(test_root)

		local plugin = require("pluginloader"):getPluginInstance("folderlock")
		local original_flush = plugin.settings.flush
		plugin.settings.flush = function() end

		fm.file_chooser:changeToPath(locked_dir)
		fastforward_ui_events()
		local dialog = find_password_dialog()
		assert.is_not_nil(dialog)
		dialog:setInputText(password)
		dialog.buttons[1][2].callback()
		fastforward_ui_events()
		assert.are.equal(locked_path, ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path)
		assert.are.equal(legacy, plugin.registry[locked_path], "failed migration must retain the legacy verifier")
		assert.are.equal(legacy, LuaSettings:open(registry_file):readSetting("locks")[locked_path])

		plugin.settings.flush = original_flush
		fm.file_chooser:changeToPath(test_root)
		fm.file_chooser:changeToPath(locked_dir)
		fastforward_ui_events()
		dialog = find_password_dialog()
		assert.is_not_nil(dialog)
		dialog:setInputText(password)
		dialog.buttons[1][2].callback()
		fastforward_ui_events()

		if plugin.hasher.canGenerateModern() then
			assert.are.equal("pbkdf2-hmac-sha1", plugin.registry[locked_path].algorithm)
			assert.are.same(plugin.registry, LuaSettings:open(registry_file):readSetting("locks"))
		else
			assert.are.equal(legacy, plugin.registry[locked_path])
		end
	end)

	it("throttles after three failures and reports the current cooldown", function()
		local locked_path = ffiUtil.realpath(locked_dir) or locked_dir
		seed_registry({ [locked_path] = djb2_hash("secret123") })
		create_filemanager(test_root)

		local plugin = require("pluginloader"):getPluginInstance("folderlock")
		fm.file_chooser:changeToPath(locked_dir)
		fastforward_ui_events()
		for attempt = 1, 3 do
			local dialog = find_password_dialog()
			assert.is_not_nil(dialog)
			dialog:setInputText("wrong-password")
			dialog.buttons[1][2].callback()
			if attempt < 3 then
				fastforward_ui_events()
				assert.is_not_nil(find_password_dialog())
				assert.are.equal(attempt, plugin.password_attempts[locked_path].failures)
			end
		end

		assert.is_nil(find_password_dialog(), "third failure should close the password prompt")
		local notice = find_info_message_containing("Try again in")
		assert.is_not_nil(notice, "third failure should show the cooldown")
		assert.is_truthy(notice.text:find("30 seconds", 1, true))
		UIManager:close(notice)
		local remaining = plugin:getPasswordCooldown(locked_path)
		assert.is_true(remaining > 0 and remaining <= 30, "third failure should start a 30-second cooldown")
		assert.are.equal(0, plugin:getPasswordCooldown("another-lock"))

		plugin.password_attempts[locked_path].cooldown_until = Time.now() + Time.s(15)
		local denied_message
		plugin:promptUnlockOrBlock(locked_path, function() error("cooldown allowed access") end, function(message)
			denied_message = message
		end)
		assert.is_truthy(denied_message:find("15 seconds", 1, true))
		assert.is_nil(find_password_dialog(), "cooldown should block before showing a prompt")

		plugin.password_attempts[locked_path].cooldown_until = Time.now() - Time.s(1)
		assert.are.equal(0, plugin:getPasswordCooldown(locked_path), "expired cooldown should clear the failure state")

		local allowed = false
		plugin:promptUnlockOrBlock(locked_path, function() allowed = true end, function() end)
		local dialog = find_password_dialog()
		assert.is_not_nil(dialog, "expired cooldown should allow a new password prompt")
		plugin.password_attempts[locked_path] = { failures = 2 }
		dialog:setInputText("secret123")
		dialog.buttons[1][2].callback()
		fastforward_ui_events()
		assert.is_true(allowed)
		assert.is_nil(plugin.password_attempts[locked_path], "successful password should clear failures")

		allowed = false
		plugin:promptUnlockOrBlock(locked_path, function() allowed = true end, function(message)
			denied_message = message
		end)
		dialog = find_password_dialog()
		assert.is_not_nil(dialog)
		plugin.password_attempts[locked_path] = { failures = 0, cooldown_until = Time.now() + Time.s(15) }
		dialog:setInputText("secret123")
		dialog.buttons[1][2].callback()
		fastforward_ui_events()
		assert.is_false(allowed, "cooldown should be rechecked when submitting an open prompt")
		assert.is_truthy(denied_message:find("15 seconds", 1, true))
		assert.is_nil(find_password_dialog())
	end)

	it("shares attempt state across FileManager plugin instances", function()
		local locked_path = ffiUtil.realpath(locked_dir) or locked_dir
		seed_registry({ [locked_path] = djb2_hash("secret123") })
		create_filemanager(test_root)

		local first_plugin = require("pluginloader"):getPluginInstance("folderlock")
		fm.file_chooser:changeToPath(locked_dir)
		fastforward_ui_events()
		for attempt = 1, 2 do
			local dialog = find_password_dialog()
			assert.is_not_nil(dialog)
			dialog:setInputText("wrong-password")
			dialog.buttons[1][2].callback()
			fastforward_ui_events()
		end
		assert.are.equal(2, first_plugin.password_attempts[locked_path].failures)

		fm:onClose()
		fm = nil
		UIManager:quit()
		create_filemanager(test_root)

		local second_plugin = require("pluginloader"):getPluginInstance("folderlock")
		assert.are.equal(first_plugin.password_attempts, second_plugin.password_attempts)
		local items = get_manage_locked_folders_item().sub_item_table_func()
		items[1].callback({ item_table = items, updateItems = function() end })
		fastforward_ui_events()
		local dialog = find_password_dialog()
		assert.is_not_nil(dialog)
		dialog:setInputText("wrong-password")
		dialog.buttons[1][2].callback()
		assert.is_nil(find_password_dialog(), "third failure across instances should start cooldown")
		assert.is_true(second_plugin:getPasswordCooldown(locked_path) > 0)
		assert.is_not_nil(second_plugin.registry[locked_path])
	end)

	it("does not persist password-attempt state in the lock registry", function()
		local locked_path = ffiUtil.realpath(locked_dir) or locked_dir
		local entries = { [locked_path] = djb2_hash("secret123") }
		seed_registry(entries)
		create_filemanager(test_root)

		local plugin = require("pluginloader"):getPluginInstance("folderlock")
		fm.file_chooser:changeToPath(locked_dir)
		fastforward_ui_events()
		local dialog = find_password_dialog()
		assert.is_not_nil(dialog)
		dialog:setInputText("wrong-password")
		dialog.buttons[1][2].callback()
		fastforward_ui_events()
		assert.are.equal(1, plugin.password_attempts[locked_path].failures)

		plugin:saveLocksRegistry()
		local persisted = LuaSettings:open(registry_file)
		assert.are.same({ locks = entries }, persisted.data)
	end)

	it("applies cooldown to inherited navigation while leaving other locks available", function()
		local parent_path = ffiUtil.realpath(locked_dir) or locked_dir
		local other_lock_path = ffiUtil.realpath(open_dir) or open_dir
		seed_registry({
			[parent_path] = djb2_hash("parent-password"),
			[other_lock_path] = djb2_hash("other-password"),
		})
		create_filemanager(test_root)

		local plugin = require("pluginloader"):getPluginInstance("folderlock")
		plugin.password_attempts[parent_path] = { failures = 0, cooldown_until = Time.now() + Time.s(30) }
		local before = ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path
		fm.file_chooser:changeToPath(locked_sub_dir)
		fastforward_ui_events()
		assert.is_nil(find_password_dialog(), "inherited path must not prompt during cooldown")
		assert.are.equal(before, ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path)

		fm.file_chooser:changeToPath(open_dir)
		fastforward_ui_events()
		local dialog = find_password_dialog()
		assert.is_not_nil(dialog, "a different lock must not inherit the parent's cooldown")
		dialog:setInputText("other-password")
		dialog.buttons[1][2].callback()
		fastforward_ui_events()
		assert.are.equal(other_lock_path, ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path)

		fm.file_chooser:changeToPath(test_root)
		plugin.password_attempts[parent_path].cooldown_until = Time.now() - Time.s(1)
		fm.file_chooser:changeToPath(locked_sub_dir)
		fastforward_ui_events()
		dialog = find_password_dialog()
		assert.is_not_nil(dialog, "navigation should prompt after cooldown expires")
		dialog:setInputText("parent-password")
		dialog.buttons[1][2].callback()
		fastforward_ui_events()
		local child_path = ffiUtil.realpath(locked_sub_dir) or locked_sub_dir
		assert.are.equal(child_path, ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path)
	end)

	it("applies cooldown to inherited file opening", function()
		local parent_path = ffiUtil.realpath(locked_dir) or locked_dir
		local child_book = locked_sub_dir .. "/book.txt"
		local book = assert(io.open(child_book, "w"))
		book:write("test book")
		book:close()
		seed_registry({ [parent_path] = djb2_hash("parent-password") })
		create_filemanager(test_root)

		local plugin = require("pluginloader"):getPluginInstance("folderlock")
		plugin.password_attempts[parent_path] = { failures = 0, cooldown_until = Time.now() + Time.s(30) }
		local opened_file
		fm.openFile = function(_, file) opened_file = file end
		local FileManagerUtil = require("apps/filemanager/filemanagerutil")
		FileManagerUtil.openFile(fm, child_book, nil, true)
		fastforward_ui_events()
		assert.is_nil(find_password_dialog(), "file must not prompt during cooldown")
		assert.is_nil(opened_file, "file must remain closed during cooldown")

		plugin.password_attempts[parent_path].cooldown_until = Time.now() - Time.s(1)
		FileManagerUtil.openFile(fm, child_book, nil, true)
		fastforward_ui_events()
		local dialog = find_password_dialog()
		assert.is_not_nil(dialog, "file opening should prompt after cooldown expires")
		dialog:setInputText("parent-password")
		dialog.buttons[1][2].callback()
		fastforward_ui_events()
		assert.are.equal(child_book, opened_file)
	end)

	it("scenario: inherited parent lock verifies its password when entering a child", function()
		local parent_path = ffiUtil.realpath(locked_dir) or locked_dir
		local child_path = ffiUtil.realpath(locked_sub_dir) or locked_sub_dir
		seed_registry({ [parent_path] = djb2_hash("parent-password") })
		create_filemanager(test_root)

		local before = ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path
		fm.file_chooser:changeToPath(locked_sub_dir)
		fastforward_ui_events()

		local dialog = find_password_dialog()
		assert.is_not_nil(dialog, "password dialog should appear for child path protected by parent")
		dialog:setInputText("wrong-password")
		dialog.buttons[1][2].callback()
		fastforward_ui_events()
		assert.is_not_nil(find_password_dialog(), "wrong password must not allow inherited access")
		assert.are.equal(before, ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path)

		dialog = find_password_dialog()
		dialog:setInputText("parent-password")
		dialog.buttons[1][2].callback()
		fastforward_ui_events()
		assert.are.equal(child_path, ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path)
	end)

	it("scenario: missing matched lock hash denies inherited access", function()
		local parent_path = ffiUtil.realpath(locked_dir) or locked_dir
		seed_registry({ [parent_path] = djb2_hash("parent-password") })
		create_filemanager(test_root)

		local before = ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path
		fm.file_chooser:changeToPath(locked_sub_dir)
		fastforward_ui_events()

		local dialog = find_password_dialog()
		assert.is_not_nil(dialog)
		local plugin = require("pluginloader"):getPluginInstance("folderlock")
		plugin.registry[parent_path] = nil
		dialog:setInputText("anything")
		dialog.buttons[1][2].callback()
		fastforward_ui_events()

		assert.is_nil(find_password_dialog(), "stale prompt should close when its lock entry is missing")
		assert.are.equal(before, ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path)
	end)

	it("scenario: inherited parent lock verifies before opening a file", function()
		local parent_path = ffiUtil.realpath(locked_dir) or locked_dir
		local child_book = locked_sub_dir .. "/book.txt"
		local book = assert(io.open(child_book, "w"))
		book:write("test book")
		book:close()
		seed_registry({ [parent_path] = djb2_hash("parent-password") })
		create_filemanager(test_root)
		local opened_file
		fm.openFile = function(_, file) opened_file = file end

		local FileManagerUtil = require("apps/filemanager/filemanagerutil")
		FileManagerUtil.openFile(fm, child_book, nil, true)
		fastforward_ui_events()
		local dialog = find_password_dialog()
		assert.is_not_nil(dialog, "opening a file under a locked parent should prompt")
		dialog:setInputText("wrong-password")
		dialog.buttons[1][2].callback()
		fastforward_ui_events()
		assert.is_nil(opened_file, "wrong parent password must not open inherited file")
		assert.is_not_nil(find_password_dialog(), "wrong parent password should leave the prompt available")

		dialog = find_password_dialog()
		dialog:setInputText("parent-password")
		dialog.buttons[1][2].callback()
		fastforward_ui_events()
		assert.are.equal(child_book, opened_file)
	end)

	it("scenario: explicit child lock takes precedence over locked parent", function()
		local parent_path = ffiUtil.realpath(locked_dir) or locked_dir
		local child_path = ffiUtil.realpath(locked_sub_dir) or locked_sub_dir
		seed_registry({
			[parent_path] = djb2_hash("parent-password"),
			[child_path] = djb2_hash("child-password"),
		})
		create_filemanager(test_root)

		fm.file_chooser:changeToPath(locked_sub_dir)
		fastforward_ui_events()
		local dialog = find_password_dialog()
		assert.is_not_nil(dialog)
		dialog:setInputText("parent-password")
		dialog.buttons[1][2].callback()
		fastforward_ui_events()
		assert.is_not_nil(find_password_dialog(), "parent password must not override explicit child lock")

		dialog = find_password_dialog()
		dialog:setInputText("child-password")
		dialog.buttons[1][2].callback()
		fastforward_ui_events()
		assert.are.equal(child_path, ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path)
	end)

	it("scenario: lock enforcement persists after FileManager/plugin re-init", function()
		local hash = djb2_hash("secret123")
		seed_registry({
			[ffiUtil.realpath(locked_dir) or locked_dir] = hash,
		})

		-- First runtime instance: lock is enforced
		create_filemanager(test_root)
		local before_first = ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path
		fm.file_chooser:changeToPath(locked_sub_dir)
		fastforward_ui_events()
		local after_first = ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path
		assert.are.equal(before_first, after_first, "first instance should block locked child path")

		local first_dialog = find_password_dialog()
		assert.is_not_nil(first_dialog, "first instance should show lock prompt")
		UIManager:close(first_dialog)

		-- Re-init runtime context without reseeding registry (persistence check)
		if fm then
			fm:onClose()
			fm = nil
		end
		UIManager:quit()

		reset_global_plugin_state()

		create_filemanager(test_root)
		local before_second = ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path
		fm.file_chooser:changeToPath(locked_sub_dir)
		fastforward_ui_events()
		local after_second = ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path
		assert.are.equal(before_second, after_second, "re-init instance should still block locked child path")

		local second_dialog = find_password_dialog()
		assert.is_not_nil(second_dialog, "re-init instance should still show lock prompt")
		UIManager:close(second_dialog)
	end)

	describe("Long-press menu button", function()
		it("shows Lock folder for unlocked folder", function()
			seed_registry({})
			create_filemanager(test_root)

			local row_func = fm.file_dialog_added_buttons[1]
			assert.is_not_nil(row_func, "row_func should be registered")

			local result = row_func(open_dir, false, nil)
			assert.is_not_nil(result, "should return a button row for folders")
			assert.are.equal("Lock folder", result[1].text)
		end)

		it("shows Remove Lock for locked folder", function()
			local locked_path = ffiUtil.realpath(locked_dir) or locked_dir
			seed_registry({
				[locked_path] = djb2_hash("secret123"),
			})
			create_filemanager(test_root)

			local row_func = fm.file_dialog_added_buttons[1]
			assert.is_not_nil(row_func, "row_func should be registered")

			local result = row_func(locked_dir, false, nil)
			assert.is_not_nil(result, "should return a button row for locked folder")
			assert.are.equal("Remove Lock", result[1].text)
		end)

		it("shows Lock folder for folder inside locked parent", function()
			local locked_path = ffiUtil.realpath(locked_dir) or locked_dir
			seed_registry({
				[locked_path] = djb2_hash("secret123"),
			})
			create_filemanager(test_root)

			local row_func = fm.file_dialog_added_buttons[1]
			assert.is_not_nil(row_func, "row_func should be registered")

			local result = row_func(locked_sub_dir, false, nil)
			assert.is_not_nil(result, "should return a button row for child folder")
			assert.are.equal("Lock folder", result[1].text)
		end)
	end)

	describe("Manage locked folders menu", function()
		it("shows an empty state when no folders are locked", function()
			seed_registry({})
			create_filemanager(test_root)

			local items = get_manage_locked_folders_item().sub_item_table_func()
			assert.are.equal(1, #items)
			assert.are.equal("No locked folders", items[1].text)
			assert.is_false(items[1].enabled)
		end)

		it("lists explicit locks once in sorted order", function()
			local parent_path = ffiUtil.realpath(locked_dir) or locked_dir
			local child_path = ffiUtil.realpath(locked_sub_dir) or locked_sub_dir
			seed_registry({
				[child_path] = djb2_hash("child-password"),
				[parent_path] = djb2_hash("parent-password"),
			})
			create_filemanager(test_root)

			local items = get_manage_locked_folders_item().sub_item_table_func()
			assert.are.equal(2, #items)
			assert.are.equal(parent_path, items[1].text)
			assert.are.equal(child_path, items[2].text)
		end)

		it("removes a selected lock and refreshes the list after the correct password", function()
			local parent_path = ffiUtil.realpath(locked_dir) or locked_dir
			local child_path = ffiUtil.realpath(locked_sub_dir) or locked_sub_dir
			seed_registry({
				[parent_path] = djb2_hash("parent-password"),
				[child_path] = djb2_hash("child-password"),
			})
			create_filemanager(test_root)

			local plugin = require("pluginloader"):getPluginInstance("folderlock")
			local items = get_manage_locked_folders_item().sub_item_table_func()
			local menu = {
				item_table = items,
				page = 2,
				updateItems = function(self) self.updated = true end,
			}
			items[1].callback(menu)
			fastforward_ui_events()

			local dialog = find_password_dialog()
			assert.is_not_nil(dialog, "selecting a lock should prompt for its password")
			dialog:setInputText("parent-password")
			dialog.buttons[1][2].callback()
			fastforward_ui_events()

			assert.is_nil(plugin.registry[parent_path])
			assert.is_not_nil(plugin.registry[child_path])
			assert.are.equal(1, #menu.item_table)
			assert.are.equal(child_path, menu.item_table[1].text)
			assert.are.equal(1, menu.page)
			assert.is_true(menu.updated)
		end)

		it("removes the exact registry key without re-normalizing it", function()
			local parent_path = ffiUtil.realpath(locked_dir) or locked_dir
			local target_path = ffiUtil.realpath(locked_sub_dir) or locked_sub_dir
			local target_hash = djb2_hash("target-password")
			seed_registry({
				[parent_path] = djb2_hash("selected-password"),
				[target_path] = target_hash,
			})
			create_filemanager(test_root)

			local plugin = require("pluginloader"):getPluginInstance("folderlock")
			local original_normalize = plugin.hasher.normalize
			-- Simulate the recorded path now resolving through a symlink to another locked path.
			plugin.hasher.normalize = function(path)
				if path == parent_path then
					return target_path
				end
				return original_normalize(path)
			end
			local removed = plugin:removeLock(parent_path)
			plugin.hasher.normalize = original_normalize

			assert.is_true(removed)
			assert.is_nil(plugin.registry[parent_path])
			assert.are.equal(target_hash, plugin.registry[target_path])
		end)

		it("throttles lock removal after three wrong passwords", function()
			local locked_path = ffiUtil.realpath(locked_dir) or locked_dir
			local password_hash = djb2_hash("secret123")
			seed_registry({ [locked_path] = password_hash })
			create_filemanager(test_root)

			local plugin = require("pluginloader"):getPluginInstance("folderlock")
			local items = get_manage_locked_folders_item().sub_item_table_func()
			local menu = {
				item_table = items,
				page = 1,
				updateItems = function(self) self.updated = true end,
			}
			items[1].callback(menu)
			fastforward_ui_events()
			for attempt = 1, 3 do
				local dialog = find_password_dialog()
				assert.is_not_nil(dialog, "lock removal should prompt before cooldown")
				dialog:setInputText("wrong-password")
				dialog.buttons[1][2].callback()
				if attempt < 3 then
					fastforward_ui_events()
					assert.is_not_nil(find_password_dialog())
				end
			end

			assert.is_nil(find_password_dialog(), "third failure should close the removal prompt")
			local notice = find_info_message_containing("Try again in")
			assert.is_not_nil(notice, "third removal failure should show the cooldown")
			assert.is_truthy(notice.text:find("30 seconds", 1, true))
			UIManager:close(notice)
			assert.are.equal(password_hash, plugin.registry[locked_path])
			assert.are.equal(0, plugin:getPasswordCooldown("another-lock"))

			items[1].callback(menu)
			assert.is_nil(find_password_dialog(), "removal should remain blocked during cooldown")
			notice = find_info_message_containing("Try again in")
			assert.is_not_nil(notice)
			UIManager:close(notice)

			plugin.password_attempts[locked_path].cooldown_until = Time.now() + Time.s(15)
			items[1].callback(menu)
			notice = find_info_message_containing("Try again in")
			assert.is_not_nil(notice)
			assert.is_truthy(notice.text:find("15 seconds", 1, true))
			UIManager:close(notice)

			plugin.password_attempts[locked_path].cooldown_until = Time.now() - Time.s(1)
			items[1].callback(menu)
			fastforward_ui_events()
			local dialog = find_password_dialog()
			assert.is_not_nil(dialog, "removal should prompt again after cooldown expires")
			plugin.password_attempts[locked_path] = { failures = 0, cooldown_until = Time.now() + Time.s(15) }
			dialog:setInputText("secret123")
			dialog.buttons[1][2].callback()
			assert.is_not_nil(plugin.registry[locked_path], "an open removal prompt must recheck cooldown")
			assert.is_nil(find_password_dialog())
			notice = find_info_message_containing("Try again in")
			assert.is_not_nil(notice)
			assert.is_truthy(notice.text:find("15 seconds", 1, true))
			UIManager:close(notice)

			plugin.password_attempts[locked_path].cooldown_until = Time.now() - Time.s(1)
			items[1].callback(menu)
			fastforward_ui_events()
			dialog = find_password_dialog()
			assert.is_not_nil(dialog)
			dialog:setInputText("secret123")
			dialog.buttons[1][2].callback()
			fastforward_ui_events()

			assert.is_nil(plugin.registry[locked_path])
			assert.is_nil(plugin.password_attempts[locked_path])
			assert.is_true(menu.updated)
			assert.are.equal("No locked folders", menu.item_table[1].text)
		end)

		it("keeps the lock and list unchanged after wrong password or cancel", function()
			local locked_path = ffiUtil.realpath(locked_dir) or locked_dir
			local password_hash = djb2_hash("secret123")
			seed_registry({ [locked_path] = password_hash })
			create_filemanager(test_root)

			local plugin = require("pluginloader"):getPluginInstance("folderlock")
			local items = get_manage_locked_folders_item().sub_item_table_func()
			local menu = {
				item_table = items,
				updateItems = function(self) self.updated = true end,
			}
			items[1].callback(menu)
			fastforward_ui_events()

			local dialog = find_password_dialog()
			assert.is_not_nil(dialog)
			dialog:setInputText("wrong-password")
			dialog.buttons[1][2].callback()
			fastforward_ui_events()

			assert.are.equal(password_hash, plugin.registry[locked_path])
			assert.are.equal(items, menu.item_table)
			assert.is_nil(menu.updated)

			dialog = find_password_dialog()
			assert.is_not_nil(dialog)
			dialog.buttons[1][1].callback()
			fastforward_ui_events()

			assert.are.equal(password_hash, plugin.registry[locked_path])
			assert.are.equal(items, menu.item_table)
			assert.is_nil(menu.updated)
		end)

		it("keeps an explicit child lock enforced after removing its parent", function()
			local parent_path = ffiUtil.realpath(locked_dir) or locked_dir
			local child_path = ffiUtil.realpath(locked_sub_dir) or locked_sub_dir
			local child_book = locked_sub_dir .. "/book.txt"
			local book = assert(io.open(child_book, "w"))
			book:write("test book")
			book:close()
			seed_registry({
				[parent_path] = djb2_hash("parent-password"),
				[child_path] = djb2_hash("child-password"),
			})
			create_filemanager(test_root)

			local items = get_manage_locked_folders_item().sub_item_table_func()
			local menu = {
				item_table = items,
				page = 1,
				updateItems = function(self) self.updated = true end,
			}
			items[1].callback(menu)
			fastforward_ui_events()

			local dialog = find_password_dialog()
			assert.is_not_nil(dialog)
			dialog:setInputText("parent-password")
			dialog.buttons[1][2].callback()
			fastforward_ui_events()

			local plugin = require("pluginloader"):getPluginInstance("folderlock")
			assert.is_nil(plugin.registry[parent_path])
			assert.is_not_nil(plugin.registry[child_path])
			assert.are.equal(child_path, menu.item_table[1].text)

			local FileManagerUtil = require("apps/filemanager/filemanagerutil")
			FileManagerUtil.openFile(fm, child_book, nil, true)
			fastforward_ui_events()
			dialog = find_password_dialog()
			assert.is_not_nil(dialog, "opening a book inside the explicit child lock should prompt")
			UIManager:close(dialog)

			local before = ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path
			fm.file_chooser:changeToPath(locked_sub_dir)
			fastforward_ui_events()
			assert.are.equal(before, ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path)

			dialog = find_password_dialog()
			assert.is_not_nil(dialog, "navigating into the explicit child lock should prompt")
			dialog:setInputText("child-password")
			dialog.buttons[1][2].callback()
			fastforward_ui_events()
			assert.are.equal(child_path, ffiUtil.realpath(fm.file_chooser.path) or fm.file_chooser.path)
		end)
	end)

	describe("Update system", function()
		it("smoke: updater module loads and reports version", function()
			local Updater = require("util/folderlock_updater")
			local v = Updater.get_current_version()
			assert.is_not_nil(v)
			assert.is_true(type(v) == "string")
		end)

		it("smoke: URL override round-trips", function()
			local Updater = require("util/folderlock_updater")
			local test_url = "http://127.0.0.1:18080/latest.json"
			local default = Updater.get_latest_release_url()
			Updater.set_latest_release_url(test_url)
			assert.are.equal(Updater.get_latest_release_url(), test_url)
			Updater.set_latest_release_url(nil)
			assert.are.equal(Updater.get_latest_release_url(), default)
		end)

		it("smoke: recover_or_cleanup runs without error", function()
			local Updater = require("util/folderlock_updater")
			local ok, err = Updater.recover_or_cleanup()
			assert.is_true(ok, tostring(err))
		end)
	end)

	describe("Locked preview privacy", function()
		it("is opt-in and persists independently in Folder Lock settings", function()
			create_filemanager(test_root)
			local plugin = require("pluginloader"):getPluginInstance("folderlock")
			local item = get_hide_previews_item(plugin)
			assert.is_not_nil(item)
			assert.is_false(item.checked_func())

			item.callback()
			assert.is_true(plugin.hide_locked_previews)
			assert.is_true(LuaSettings:open(registry_file):readSetting("hide_locked_previews"))
		end)

		it("redacts locked History rows without mutating saved history", function()
			local locked_file = locked_dir .. "/private.epub"
			local public_file = open_dir .. "/public.epub"
			for _, path in ipairs({ locked_file, public_file }) do
				local file = assert(io.open(path, "w"))
				file:write("test")
				file:close()
			end
			seed_registry({ [ffiUtil.realpath(locked_dir) or locked_dir] = djb2_hash("secret123") })
			seed_preview_setting(true)
			load_plugin("coverbrowser.koplugin")
			package.path = "plugins/coverbrowser.koplugin/?.lua;" .. package.path
			create_filemanager(test_root)
			assert.is_true(fm.folderlock.preview_adapter_ready)
			fm.coverbrowser.setupWidgetDisplayMode("history", "mosaic_image")

			local history = require("readhistory")
			read_history_before = history.hist
			history.hist = {
				{ file = locked_file, text = "Private title", mandatory = "100%", status = "complete", select_enabled = true },
				{ file = public_file, text = "Public title", mandatory = "50%", status = "reading", select_enabled = true },
			}
			fm.history:onShowHist()
			fastforward_ui_events()

			local rows = fm.history.booklist_menu.item_table
			assert.are.equal("Locked", rows[1].text)
			assert.is_nil(rows[1].mandatory)
			assert.is_false(rows[1].opened)
			assert.are.equal(locked_file, rows[1].file)
			assert.are.equal("Public title", rows[2].text)
			assert.are.equal("Private title", history.hist[1].text)
			assert.is_true(rows[1]._folderlock_hidden)
			local userpatch = require("userpatch")
			local MosaicMenuItem = userpatch.getUpValue(require("mosaicmenu")._updateItemsBuildUI, "MosaicMenuItem")
			assert.is_true(MosaicMenuItem._folderlock_preview_wrapped)
			local item = {
				entry = { _folderlock_hidden = true, dim = true },
				filepath = locked_file,
				_underline_container = { dimen = require("ui/geometry"):new({ w = 100, h = 100 }) },
			}
			assert.is_true(MosaicMenuItem.update(item))
			assert.is_true(item.bookinfo_found)
			assert.are.equal("", item.filepath)
			assert.is_true(item._underline_container[1][1].dim)
			assert.is_not_nil(item._underline_container[1])
			local ListMenuItem = userpatch.getUpValue(require("listmenu")._updateItemsBuildUI, "ListMenuItem")
			assert.is_true(ListMenuItem._folderlock_preview_wrapped)
			local list_item = {
				entry = { _folderlock_hidden = true, dim = true },
				filepath = locked_file,
				_underline_container = { dimen = require("ui/geometry"):new({ w = 100, h = 50 }) },
			}
			assert.is_true(ListMenuItem.update(list_item))
			assert.are.equal("", list_item.filepath)
			assert.are.equal(require("ffi/blitbuffer").COLOR_DARK_GRAY, list_item._underline_container[1][2][1].fgcolor)
			assert.is_not_nil(list_item._underline_container[1])

			assert.is_true(fm.history.booklist_menu._folderlock_preview_hooks)
			assert.are.equal("history", fm.history.booklist_menu.name)
			assert.are.equal(fm.history, fm.history.booklist_menu._manager)
			assert.is_true(fm.folderlock.hide_locked_previews)
			assert.is_true(fm.folderlock:isPathLocked(rows[1].file))
			assert.is_true(fm.history.booklist_menu:onMenuHold(rows[1]))
			assert.is_nil(fm.history.booklist_menu.file_dialog)
			fm.history.booklist_menu.close_callback()

			local collections = require("readcollection")
			read_collection_before = { coll = collections.coll, coll_settings = collections.coll_settings }
			local collection_name = "folderlock-test"
			collections.coll = {
				[collection_name] = {
					[locked_file] = { file = locked_file, text = "Private collection title", order = 1, attr = lfs.attributes(locked_file) },
				},
			}
			collections.coll_settings = { [collection_name] = { order = 1 } }
			fm.collections:onShowColl(collection_name)
			fastforward_ui_events()
			assert.are.equal("Locked", fm.collections.booklist_menu.item_table[1].text)
			assert.are.equal(locked_file, fm.collections.booklist_menu.item_table[1].file)
			fm.collections.booklist_menu.close_callback()

			local FileSearcher = require("apps/filemanager/filemanagerfilesearcher")
			search_results_before = { results = FileSearcher.search_results, search_string = FileSearcher.search_string }
			FileSearcher.search_results = {
				{ path = locked_file, text = "Private search title", is_file = true, mandatory = "metadata" },
				{ path = public_file, text = "Public search title", is_file = true, mandatory = "metadata" },
			}
			FileSearcher.search_string = "private"
			fm.filesearcher:onShowSearchResults(true)
			fastforward_ui_events()
			assert.are.equal("Locked", fm.filesearcher.booklist_menu.item_table[1].text)
			assert.are.equal(locked_file, fm.filesearcher.booklist_menu.item_table[1].path)
			assert.are.equal("Private search title", FileSearcher.search_results[1].text)
			fm.filesearcher.booklist_menu.close_callback()

			require("apps/filemanager/filemanagerutil").openFile(fm, locked_file, nil, true)
			fastforward_ui_events()
			local dialog = find_password_dialog()
			assert.is_not_nil(dialog, "preview privacy must not bypass file-open protection")
			UIManager:close(dialog)
		end)
	end)

end)
