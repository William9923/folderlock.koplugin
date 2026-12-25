local _ = require("gettext")
local util = require("util")

local FolderLockPreview = {}
local protected_views = {
	history = true,
	collections = true,
	filesearcher = true,
}

local function folderLockFor(menu)
	local manager = menu and menu._manager
	return manager and manager.ui and manager.ui.folderlock
end

local function isProtected(menu, item)
	if not menu or not protected_views[menu.name] or not item then
		return false
	end
	local folderlock = folderLockFor(menu)
	local path = item.file or item.path
	return folderlock and folderlock.hide_locked_previews and path and folderlock:isPathLocked(path)
end

local function redactItems(menu, items)
	local redacted = {}
	for key, item in pairs(items or {}) do
		if type(key) == "number" and type(item) == "table" then
			item = util.tableDeepCopy(item)
			if isProtected(menu, item) then
				item.text = _("Locked")
				item.mandatory = nil
				item.mandatory_dim = nil
				item.opened = false
				item.been_opened = false
				item.bold = nil
				item.status = nil
				item.percent_finished = nil
				item.pages = nil
				item.doc_props = nil
				item.has_cover = nil
				item.description = nil
				item._folderlock_hidden = true
			end
		end
		redacted[key] = item
	end
	return redacted
end

local function installMenuHooks(menu)
	if menu._folderlock_preview_hooks then
		return
	end
	menu._folderlock_preview_hooks = true

	local switchItemTable = menu.switchItemTable
	menu.switchItemTable = function(self, title, items, ...)
		return switchItemTable(self, title, redactItems(self, items), ...)
	end

	local onMenuHold = menu.onMenuHold
	menu.onMenuHold = function(self, item, ...)
		if isProtected(self, item) then
			local UIManager = require("ui/uimanager")
			local InfoMessage = require("ui/widget/infomessage")
			UIManager:show(InfoMessage:new({ text = _("Preview hidden for locked folder."), timeout = 2 }))
			return true
		end
		if onMenuHold then
			return onMenuHold(self, item, ...)
		end
		return true
	end
end

local function classMethod(instance, name)
	local mt = getmetatable(instance)
	local index = mt and mt.__index
	return type(index) == "table" and index[name] or nil
end

local function wrapView(module, showMethod)
	module._folderlock_preview_wrapped = module._folderlock_preview_wrapped or {}
	if module._folderlock_preview_wrapped[showMethod] then
		return
	end
	local show = module[showMethod]
	local fallbackUpdate = module.updateItemTable
	local updateWrapper = function(self, ...)
		local menu = self.booklist_menu
		local folderlock = folderLockFor(menu)
		if folderlock and folderlock.hide_locked_previews then
			installMenuHooks(menu)
		end
		local update = classMethod(self, "updateItemTable") or fallbackUpdate
		return update(self, ...)
	end
	module[showMethod] = function(self, ...)
		if not rawget(self, "_folderlock_preview_update_wrapper") then
			self._folderlock_preview_update_wrapper = updateWrapper
			self.updateItemTable = updateWrapper
		end
		return show(self, ...)
	end
	module._folderlock_preview_wrapped[showMethod] = true
end

local function isPlaceholderItem(item)
	return item.entry and item.entry._folderlock_hidden
end

local function lockedPlaceholder(item, className)
	local CenterContainer = require("ui/widget/container/centercontainer")
	local FrameContainer = require("ui/widget/container/framecontainer")
	local Geom = require("ui/geometry")
	local TextWidget = require("ui/widget/textwidget")
	local Font = require("ui/font")
	local Size = require("ui/size")
	local Blitbuffer = require("ffi/blitbuffer")
	local container = item._underline_container
	if not container then
		return false
	end
	if container[1] and container[1].free then
		container[1]:free()
	end
	local dimen = container.dimen
	local selected = item.entry.dim
	local selected_color = selected and Blitbuffer.COLOR_DARK_GRAY or nil
	if className == "ListMenuItem" then
		local VerticalGroup = require("ui/widget/verticalgroup")
		local VerticalSpan = require("ui/widget/verticalspan")
		local underline_h = item.underline_h or 1
		local body_h = math.max(1, dimen.h - 2 * underline_h)
		container[1] = VerticalGroup:new({
			VerticalSpan:new({ width = underline_h }),
			CenterContainer:new({
				dimen = Geom:new({ w = dimen.w, h = body_h }),
				TextWidget:new({ text = _("Locked"), face = Font:getFace("cfont", math.max(12, math.floor(body_h * 0.35))), fgcolor = selected_color }),
			}),
		})
	else
		local border = Size.border.thin
		local frame_w = math.max(1, math.floor(dimen.w * 7 / 8))
		container[1] = CenterContainer:new({
			dimen = Geom:new({ w = dimen.w, h = dimen.h }),
			FrameContainer:new({
				width = frame_w,
				height = dimen.h,
				margin = 0,
				padding = 0,
				bordersize = border,
				dim = selected,
				color = selected_color,
				CenterContainer:new({
					dimen = Geom:new({ w = math.max(1, frame_w - 2 * border), h = math.max(1, dimen.h - 2 * border) }),
					TextWidget:new({ text = _("Locked"), face = Font:getFace("cfont", math.max(12, math.floor(dimen.h * 0.22))), fgcolor = selected_color }),
				}),
			}),
		})
	end
	-- CoverBrowser's mosaic paint pass uses filepath to draw Collection markers.
	item.filepath = ""
	item.bookinfo_found = true
	item.has_description = false
	item.cover_specs = nil
	item._has_cover_image = false
	item._folderlock_hidden = true
	return true
end

-- shortcut: CoverBrowser keeps its item classes local; use KOReader's upvalue accessor until it exposes a row-render hook.
local function wrapCoverBrowserItem(moduleName, buildMethod, className)
	local ok, userpatch = pcall(require, "userpatch")
	if not ok or not userpatch then
		return false
	end
	local ok_module, module = pcall(require, moduleName)
	if not ok_module or not module then
		return false
	end
	local build = module[buildMethod]
	if type(build) ~= "function" then
		return false
	end
	local class = userpatch.getUpValue(build, className)
	if type(class) ~= "table" or type(class.update) ~= "function" then
		return false
	end
	if class._folderlock_preview_wrapped then
		return true
	end
	local update = class.update
	class.update = function(self, ...)
		if isPlaceholderItem(self) then
			return lockedPlaceholder(self, className)
		end
		return update(self, ...)
	end
	class._folderlock_preview_wrapped = true
	return true
end

function FolderLockPreview.install()
	wrapView(require("apps/filemanager/filemanagerhistory"), "onShowHist")
	wrapView(require("apps/filemanager/filemanagercollection"), "onShowColl")
	wrapView(require("apps/filemanager/filemanagerfilesearcher"), "onShowSearchResults")

	local coverbrowser_enabled = false
	for _, plugin in ipairs(require("pluginloader").enabled_plugins or {}) do
		if plugin.name == "coverbrowser" then
			coverbrowser_enabled = true
			break
		end
	end
	if not coverbrowser_enabled then
		return true
	end
	local mosaic = wrapCoverBrowserItem("mosaicmenu", "_updateItemsBuildUI", "MosaicMenuItem")
	local list = wrapCoverBrowserItem("listmenu", "_updateItemsBuildUI", "ListMenuItem")
	return mosaic and list
end

return FolderLockPreview
