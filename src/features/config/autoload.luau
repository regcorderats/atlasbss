const State = require("@s/state")
const Config = require("@s/core/config")

const Services = require("@s/services")
const Player = Services.LocalPlayer
const HttpService = Services.HttpService

const DEFAULT = "default"
const AUTOLOAD_PATH = "atlas/_autoload.json"
const BACKUP_PATH = "atlas/_autoload_backup.json"
const OWN_ID = tostring(Player.UserId)

const raw_name = if type(Player.Name) == "string" then Player.Name else ""
const sanitized_name = string.gsub(raw_name, "[^%w_%-]", "_")
const OWN_DEFAULT = if sanitized_name ~= "" and string.sub(sanitized_name, 1, 1) ~= "_"
	then sanitized_name
	else `user_{OWN_ID}`

const function safe_isfile(path: string): boolean
	const ok, exists = pcall(isfile, path)
	return ok and exists == true
end

const function ensure_folder()
	const ok, exists = pcall(isfolder, "atlas")
	if not ok or not exists then
		pcall(makefolder, "atlas")
	end
end

ensure_folder()

-- stylua: ignore
if not safe_isfile(`atlas/{DEFAULT}.json`) then
	const ok, err = Config.WriteConfig(DEFAULT, "{}")
	if not ok then warn(`Failed to create default config: {err}`) end
end

type AutoloadMap = { [string]: { string }? }
local autoload_map: AutoloadMap = {}
local load_error: string?

const function try_read_autoload(path: string): (boolean, AutoloadMap?, string?)
	if not safe_isfile(path) then
		return false, nil, nil
	end

	const read_ok, raw = pcall(readfile, path)
	if not read_ok or type(raw) ~= "string" or raw == "" then
		return false, nil, if read_ok then raw else nil
	end

	const ok, map = pcall(HttpService.JSONDecode, HttpService, raw)
	if not ok or type(map) ~= "table" then
		return false, nil, raw
	end

	const parsed: AutoloadMap = {}
	for key, entry in map do
		if type(key) == "string" and key ~= "" and type(entry) == "table" then
			const config, username = entry[1], entry[2]
			if type(config) == "string" and config ~= "" and type(username) == "string" and username ~= "" then
				parsed[key] = { config, username }
			end
		end
	end

	return true, parsed, raw
end

if safe_isfile(AUTOLOAD_PATH) then
	const ok, parsed, raw = try_read_autoload(AUTOLOAD_PATH)
	if ok and parsed then
		autoload_map = parsed
	else
		const backup_ok, backup_parsed = try_read_autoload(BACKUP_PATH)
		if backup_ok and backup_parsed then
			autoload_map = backup_parsed
		else
			load_error = "Autoload profiles could not be read"
			if type(raw) == "string" and raw ~= "" and pcall(writefile, BACKUP_PATH, raw) then
				load_error = `Autoload profiles are corrupted, copy saved to {BACKUP_PATH}`
			end
		end
	end
elseif safe_isfile(BACKUP_PATH) then
	const backup_ok, backup_parsed = try_read_autoload(BACKUP_PATH)
	if backup_ok and backup_parsed then
		autoload_map = backup_parsed
	end
end

const function save_autoload_file(map: AutoloadMap): (boolean, string?)
	const ok, err = pcall(function()
		ensure_folder()
		const encoded = HttpService:JSONEncode(map)
		writefile(AUTOLOAD_PATH, encoded)
		if #encoded > 2 then
			pcall(writefile, BACKUP_PATH, encoded)
		end
	end)

	return ok, if ok then nil else tostring(err)
end

const function ensure_own_config(): string
	const own_path = `atlas/{OWN_DEFAULT}.json`
	if safe_isfile(own_path) then
		return OWN_DEFAULT
	end

	-- Migrate existing non-empty default.json into this user's dedicated config on first run
	local initial = "{}"
	const default_path = `atlas/{DEFAULT}.json`
	if safe_isfile(default_path) then
		const ok, raw = pcall(readfile, default_path)
		if ok and type(raw) == "string" and #raw > 2 then
			const dec_ok, decoded = pcall(HttpService.JSONDecode, HttpService, raw)
			if dec_ok and type(decoded) == "table" and next(decoded) ~= nil then
				initial = raw
			end
		end
	end

	const ok, err = Config.WriteConfig(OWN_DEFAULT, initial)
	if not ok then
		warn(`Failed to create user config "{OWN_DEFAULT}": {err}`)
		return DEFAULT
	end

	return OWN_DEFAULT
end

const own_entry = autoload_map[OWN_ID]
const alias = autoload_map[Player.Name]
const existing_cfg = if own_entry then own_entry[1] elseif alias then alias[1] else nil
const should_bind_user_cfg = existing_cfg == nil or existing_cfg == DEFAULT

if not own_entry or own_entry[2] ~= Player.Name or alias or should_bind_user_cfg then
	const target_cfg = if should_bind_user_cfg then ensure_own_config() else existing_cfg :: string

	autoload_map[OWN_ID] = {
		target_cfg,
		Player.Name,
	}

	if alias then
		autoload_map[Player.Name] = nil
	end

	if not load_error then
		-- stylua: ignore start
		const ok, err = save_autoload_file(autoload_map)
		if not ok then warn(`Failed to save autoload map: {err}`) end
	end
end

const function GetMap(): { string }
	const t = {}
	for _, data in autoload_map do
		table.insert(t, data[2])
	end
	return t
end

const function save_autoload(map: AutoloadMap): (boolean, string?)
	const ok, err = save_autoload_file(map)
	if ok then
		autoload_map = map
	end
	return ok, err
end

const function set_autoload_entry(index: string, entry: { string }?): (boolean, string?)
	const map = table.clone(autoload_map)
	map[index] = entry
	return save_autoload(map)
end

const function Add(username: string): (boolean, string?)
	if username == "" then
		return false, "Username cannot be empty"
	elseif username == Player.Name then
		return false, "Cannot add your own username"
	elseif autoload_map[username] then
		return false, "Username already added"
	else
		for _, data in autoload_map do
			if data[2] == username then
				return false, "Username already added"
			end
		end
	end

	-- stylua: ignore start
	const config = State.SelectedConfig
	const ok, err = set_autoload_entry(username, { config, username })
	if not ok then return false, err end
	-- stylua: ignore end

	State.SelectedProfile = {
		UserId = nil,
		Username = username,
		Autoload = config,
	}

	return true, nil
end

const function Delete(): (boolean, string?)
	const selected_profile = State.SelectedProfile
	const index = selected_profile.UserId or selected_profile.Username

	if index == OWN_ID then
		return false, "Cannot delete your own autoload profile"
	end

	-- stylua: ignore start
	const ok, err = set_autoload_entry(index, nil)
	if not ok then return false, err end
	-- stylua: ignore end

	const current_own = autoload_map[OWN_ID]
	State.SelectedProfile = {
		UserId = OWN_ID,
		Username = Player.Name,
		Autoload = if current_own then current_own[1] else State.ActiveConfig,
	}

	return true, nil
end

const function Select(username: string): (boolean, string?)
	for user_id, data in autoload_map do
		if data[2] == username then
			State.SelectedProfile = {
				UserId = user_id,
				Username = username,
				Autoload = data[1],
			}
			return true, nil
		end
	end

	return false, `Autoload not found for {username}`
end

const function Set(): (boolean, string?)
	const config = State.SelectedConfig
	const selected_profile = State.SelectedProfile
	const index = selected_profile.UserId or selected_profile.Username

	-- stylua: ignore start
	const ok, err = set_autoload_entry(index, { config, selected_profile.Username })
	if not ok then return false, err end
	-- stylua: ignore end

	selected_profile.Autoload = config
	return true, nil
end

const function SetOwn(config: string): (boolean, string?)
	const ok, err = set_autoload_entry(OWN_ID, { config, Player.Name })
	if not ok then
		return false, err
	end

	if State.SelectedProfile.UserId == OWN_ID or State.SelectedProfile.Username == Player.Name then
		State.SelectedProfile.Autoload = config
	end

	return true, nil
end

const function LoadPlayerConfig(load_config: (string) -> (boolean, string?)): string?
	-- stylua: ignore start
	const autoload = autoload_map[OWN_ID]
	if not autoload then return nil end
	-- stylua: ignore end

	const config = autoload[1]
	const ok, err = load_config(config)
	if ok then
		State.SelectedProfile.Autoload = config
		State.SelectedConfig = config
	else
		load_error = load_error or `Failed to load autoload config "{config}": {err}`
		const ok2, err2 = load_config(DEFAULT)

		if not ok2 then
			warn(`Failed to load default config: {err2}`)
		end
	end

	if load_error then
		Config.Set("autofarm", false, true)
	end

	return load_error
end

const function Redirect(name: string, replacement: string): (boolean, string?)
	const old_map = autoload_map
	local updated: AutoloadMap?

	for index, entry in old_map do
		if entry and entry[1] == name then
			const map = updated or table.clone(old_map)
			map[index] = { replacement, entry[2] }
			updated = map
		end
	end

	if updated then
		if not safe_isfile(`atlas/{replacement}.json`) then
			return false, "Cannot redirect to a missing config"
		end

		-- stylua: ignore start
		const ok, err = save_autoload(updated)
		if not ok then return false, err end
	end

	const selected = State.SelectedProfile
	const ok, err = pcall(delfile, `atlas/{name}.json`)
	pcall(delfile, `atlas/_backup_{name}.json`)

	if not ok and updated then
		const ok2, err2 = save_autoload(old_map)
		if not ok2 then
			if selected.Autoload == name then
				selected.Autoload = replacement
			end

			return false, `{err}\n{err2}`
		end
	elseif ok and updated and selected.Autoload == name then
		selected.Autoload = replacement
	end

	return ok, if ok then nil else `Failed to delete config file: {err}`
end

return {
	GetMap = GetMap,
	Add = Add,
	Delete = Delete,

	Select = Select,
	Set = Set,
	SetOwn = SetOwn,

	LoadPlayerConfig = LoadPlayerConfig,
	Redirect = Redirect,
}
