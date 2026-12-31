const Tasks = require("@s/core/tasks")
const Config = require("@s/core/config")
const StateConfig = Config.State
const GetUpdateEvent = Config.GetUpdateEvent

const Combat = require("@s/features/combat")
const Items = require("@s/listeners/state").Items
const FormatTime = require("@s/utils/format").FormatTime

const READY_ICON = utf8.char(9989)

const BOSSES = {
	{ Id = "boss_timer_commando", Name = "Commando Chick", Spawner = "Commando Chick" },
	{ Id = "boss_timer_crab", Name = "Coconut Crab", Spawner = "CoconutCrab" },
	{ Id = "boss_timer_tunnel", Name = "Tunnel Bear", Spawner = "TunnelBear" },
	{ Id = "boss_timer_kb", Name = "King Beetle", Spawner = "King Beetle Cave" },
	{ Id = "boss_timer_snail", Name = "Stump Snail", Spawner = "StumpSnail" },
}

const updates: { { Name: string, Spawner: string, Update: ((any) -> ())? } } = {}
for _, boss in BOSSES do
	table.insert(updates, {
		Name = boss.Name,
		Spawner = boss.Spawner,
		Update = GetUpdateEvent(boss.Id),
	})
end

const update_mondo = GetUpdateEvent("boss_timer_mondo")
const update_windy = GetUpdateEvent("boss_timer_windy")

Tasks.Add("boss_timers", function()
	while true do
		for _, entry in updates do
			const update = entry.Update
			if not update then
				continue
			end

			const remaining = Combat.GetRemaining(entry.Spawner)
			if remaining == nil then
				update(`{entry.Name}: ?`)
			elseif remaining <= 0 then
				update(`{entry.Name}: {READY_ICON}`)
			else
				update(`{entry.Name}: {FormatTime(remaining)}`)
			end
		end

		const fn_mondo = update_mondo
		if fn_mondo then
			const mondo = Items.Mondo
			if mondo and mondo.Parent then
				fn_mondo(`Mondo Chick: {READY_ICON}`)
			else
				fn_mondo(`Mondo Chick: {FormatTime(Combat.GetMondoTimeLeft())}`)
			end
		end

		const fn_windy = update_windy
		if fn_windy then
			const active_field = Combat.GetActiveWindyField()
			if active_field then
				fn_windy(`Windy Bee: {READY_ICON} ({active_field})`)
			else
				const _, cloud_field = Combat.FindWindyCloud()
				if cloud_field then
					fn_windy(`Windy Bee: Cloud ({cloud_field})`)
				else
					const kills = Combat.GetWindyDailyKills()
					fn_windy(`Windy Bee: None ({kills}/{StateConfig.windy_max_kills})`)
				end
			end
		end

		task.wait(1)
	end
end)
return nil
