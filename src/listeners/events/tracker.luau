const Remotes = require("@s/remotes")
const Events = Remotes.Events
const Listeners = require("@s/core/listeners")
const Tracker = require("@s/features/tracker")

-- Initial baseline sync for already-active passives & hive combos
Tracker.SyncExistingPassives()
Tracker.SyncHiveCombos(true)

-- Hook ServerItemPackEvent (Pollen & Honey packets)
const item_pack_ev = Events:FindFirstChild("ServerItemPackEvent")
if item_pack_ev and item_pack_ev:IsA("RemoteEvent") then
	Listeners.Add("tracker_item_pack", item_pack_ev.OnClientEvent:Connect(Tracker.OnItemPackEvent))
end

-- Hook PlayerAbilityEvent (ALL Passives & Ability Combos, independent of xflame/scorching toggles)
const passive_ev = Events:FindFirstChild("PlayerAbilityEvent")
if passive_ev and passive_ev:IsA("RemoteEvent") then
	Listeners.Add("tracker_passives", passive_ev.OnClientEvent:Connect(Tracker.OnPassiveEvent))
end

-- Hook ServerBuffEvent (Buff-triggered Hive Combos)
const buff_ev = Events:FindFirstChild("ServerBuffEvent")
if buff_ev and buff_ev:IsA("RemoteEvent") then
	Listeners.Add("tracker_buffs", buff_ev.OnClientEvent:Connect(Tracker.OnBuffEvent))
end

-- Hook ServerAbilityTokenEvent (Collectible token deltas for Hive Combos)
const token_ev = Events:FindFirstChild("ServerAbilityTokenEvent")
if token_ev and token_ev:IsA("RemoteEvent") then
	Listeners.Add("tracker_tokens", token_ev.OnClientEvent:Connect(Tracker.OnAbilityTokenEvent))
end

-- Hook LocalFX (FX-triggered Hive Combos like Pentamarks Triangulate -> Shooting Star)
const fx_ev = Events:FindFirstChild("LocalFX")
if fx_ev and fx_ev:IsA("RemoteEvent") then
	Listeners.Add("tracker_fx", fx_ev.OnClientEvent:Connect(Tracker.OnLocalFX))
end

-- Hook StationEvent (read-only live Mark positions for exact Pentamarks triangle-mark detection)
const station_ev = Events:FindFirstChild("StationEvent")
if station_ev and station_ev:IsA("RemoteEvent") then
	Listeners.Add("tracker_stations", station_ev.OnClientEvent:Connect(Tracker.OnStationEvent))
end

-- Hook PetalCollected (exact caught petals counter + per-color breakdown)
const petal_ev = Events:FindFirstChild("PetalCollected")
if petal_ev and petal_ev:IsA("RemoteEvent") then
	Listeners.Add("tracker_petals", petal_ev.OnClientEvent:Connect(Tracker.OnPetalCollected))
end

-- Hook ReceiveAlert (Explicit combo alert notifications)
const alert_ev = Events:FindFirstChild("ReceiveAlert")
if alert_ev and alert_ev:IsA("RemoteEvent") then
	Listeners.Add("tracker_alerts", alert_ev.OnClientEvent:Connect(Tracker.OnAlert))
end

-- Re-sync whenever HiveCombos definitions or active roster changes
pcall(function()
	const changed = Remotes.HiveCombos.Changed
	if typeof(changed) == "RBXScriptSignal" then
		Listeners.Add(
			"tracker_hive_combos",
			changed:Connect(function()
				Tracker.SyncHiveCombos(true)
			end)
		)
	end
end)

return nil
