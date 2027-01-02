const Config = require("@s/core/config")
const StateConfig = Config.State
const State = require("@s/state")
const Manager = require("@s/core/manager")
const Beequips = require("@s/features/beequips")
const SsaRoll = require("@s/features/ssa_roll")

const function update_winds()
	Manager.Cancel("field_winds", StateConfig.winds_farm, State.Task1, "Cancelled", true)
end

const function update_inspector()
	Beequips.RefreshInspector()
end

update_winds()
Config.OnChange("winds_farm", update_winds)
Config.OnChange("winds_fields_bl", update_winds)

Beequips.InitInspectorHooks()
Config.OnChange("bq_real_pot", update_inspector)
Config.OnChange("bq_wax_predictor", update_inspector)

-- Safety: never auto-start burning honey on rejoin/config load
if StateConfig.ssa_roll then
	Config.Set("ssa_roll", false, true)
end

Config.OnChange("ssa_roll", function(new, _old, loaded)
	if loaded then
		if new then
			Config.Set("ssa_roll", false, true)
		end
		return
	end

	if new then
		SsaRoll.Start()
	else
		SsaRoll.Stop("Stopped")
	end
end)

return nil
