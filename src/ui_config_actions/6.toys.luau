const Config = require("@s/core/config")
const StateConfig = Config.State
const State = require("@s/state")
const Manager = require("@s/core/manager")
const Beequips = require("@s/features/beequips")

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

return nil
