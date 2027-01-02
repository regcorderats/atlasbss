const Types = require("@s/types")
const State = require("@s/state")
const Listeners = require("@s/core/listeners")
const StateConfig = require("@s/core/config").State

const Selection = require("@s/features/rbc_selection")
const Economy = require("@s/features/rbc_economy")
const DebugLog = require("@s/utils/debug_log")

const Remotes = require("@s/remotes")
const Events = Remotes.Events
const Services = require("@s/services")
const Player = Services.LocalPlayer
const WaitWhile = Services.WaitWhile

local last_claim_attempt = 0
local prompt_seq = 0

const GetActiveChallenge = Selection.GetActiveChallenge

const function IsActive(data: Types.ClientStatCache?): boolean
	return GetActiveChallenge(data) ~= nil
end

const function IsRoundRunning(data: Types.ClientStatCache?): boolean
	const ch = GetActiveChallenge(data)
	if not ch then
		return false
	end
	const state = ch.RoundState
	return state ~= nil and state ~= "Complete" and state ~= "Lost"
end

const function GetRound(data: Types.ClientStatCache?): number
	const ch = GetActiveChallenge(data)
	return if ch and type(ch.Round) == "number" then ch.Round else 0
end

const function handle_cog_amulet()
	if not StateConfig.amulet_cog_old and not StateConfig.amulet_cog then
		return
	end

	const gui = Player.PlayerGui:FindFirstChild("ScreenGui")
	const popup_ui = if gui then gui:FindFirstChild("RewardsPopUp") else nil
	if popup_ui and popup_ui:IsA("GuiObject") then
		WaitWhile(function()
			return State.Active and not popup_ui.Visible
		end, 3.5)
		if not popup_ui.Visible then
			return
		end
		-- Wait past RewardsPopUp's 0.5s click guard (tick() - u7 < 0.5)
		task.wait(0.6)
	else
		task.wait(0.8)
	end

	const popup = Remotes.RewardsPopUp
	if not popup then
		return
	end

	const ok, upvalues = pcall(debug.getupvalues, popup.Show)
	if not ok or type(upvalues) ~= "table" then
		return
	end

	local pending: any = nil
	local pending_idx: number? = nil
	for idx, val in upvalues do
		if type(val) == "table" and val.Category == "Amulet" and type(val.Type) == "string" then
			pending = val
			pending_idx = idx
			break
		end
	end

	if not pending then
		return
	end

	if string.find(pending.Type, "Cog", 1, true) then
		const group = Remotes.Amulets.GetGroup(pending.Type)
		if group then
			Remotes.Event.ClientRejectAmulet(group, pending.Type)
			if pending_idx then
				pcall(debug.setupvalue, popup.Show, pending_idx, nil)
			end
			pcall(popup.Close)
		end
	end
end

const function ClaimEndScreenIfOpen(): boolean
	const gui = Player.PlayerGui:FindFirstChild("ScreenGui")
	const prompt = if gui then gui:FindFirstChild("RoboBearPrompt") else nil
	if not prompt or not prompt:IsA("GuiObject") or not prompt.Visible then
		return false
	end

	const end_screen = prompt:FindFirstChild("EndScreen", true)
	if not end_screen or not end_screen:IsA("GuiObject") or not end_screen.Visible then
		return false
	end

	const now = os.clock()
	if now - last_claim_attempt < 1.5 then
		return true
	end
	last_claim_attempt = now

	const claim_btn = prompt:FindFirstChild("StartRoundButton", true)
	if claim_btn and claim_btn:IsA("GuiButton") then
		for _, conn in getconnections(claim_btn.MouseButton1Click) do
			const fn = conn.Function
			if fn then
				pcall(Remotes.SecureCall, fn, Services.ReplicatedStorage.Gui.RoboBearGui)
			end
		end
	end

	WaitWhile(function()
		return State.Active and prompt.Visible
	end, 0.6)

	if prompt.Visible then
		Remotes.Event.RoboBearClaimRewards()
		pcall(Remotes.RoboBearGui.ClosePromptBox)
		pcall(Remotes.MusicPlayer.SetClientOverrideSong, nil)
	end

	DebugLog.Record("RBC", "Claimed end screen")
	task.spawn(handle_cog_amulet)
	return true
end

const function CloseInfoBoxIfOpen()
	pcall(Remotes.RoboBearGui.CloseInfoBox)
	pcall(Remotes.MusicPlayer.SetClientOverrideSong, nil)

	task.delay(0.35, function()
		if not IsRoundRunning() then
			const gui = Player.PlayerGui:FindFirstChild("ScreenGui")
			const ch_info = if gui then gui:FindFirstChild("ChallengeInfo") else nil
			const rb_info = if ch_info then ch_info:FindFirstChild("RBChallengeInfo") else nil
			if rb_info and rb_info:IsA("GuiObject") and rb_info.Visible then
				rb_info.Visible = false
			end
		end
	end)
end

const function SyncStateFromServer(): boolean
	const was_running = IsRoundRunning()
	const ok = Remotes.RefreshStat("RoboChallenges")
	if not ok then
		return false
	end

	if was_running and not IsRoundRunning() then
		State.RoboBearPendingUntil = nil
		CloseInfoBoxIfOpen()
		DebugLog.Record("RBC", "Round end desync recovered via RefreshStat")
		const console = State.Console
		if console then
			console.Warn("RBC round end desync detected, synced state from server")
		end
		if not IsActive() then
			task.spawn(function()
				task.wait(0.4)
				if not ClaimEndScreenIfOpen() then
					pcall(Remotes.RoboBearGui.ClosePromptBox)
					handle_cog_amulet()
				end
			end)
		end
	end

	return true
end

const function is_finish_button_ready(): boolean
	const gui = Player.PlayerGui:FindFirstChild("ScreenGui")
	const ch_info = if gui then gui:FindFirstChild("ChallengeInfo") else nil
	const rb_info = if ch_info then ch_info:FindFirstChild("RBChallengeInfo") else nil
	if not rb_info or not rb_info:IsA("GuiObject") or not rb_info.Visible then
		return true
	end
	const main_frame = rb_info:FindFirstChild("MainFrame")
	const btn = if main_frame then main_frame:FindFirstChild("EndRoundButton") else nil
	const txt = if btn then btn:FindFirstChild("Text1") else nil
	if txt and txt:IsA("TextLabel") then
		return txt.Text == "FINISH"
	end
	return true
end

const function EndRound(context: Types.Context, quit: boolean): boolean
	if not quit then
		WaitWhile(function()
			return not context.Cancelled and IsRoundRunning() and not is_finish_button_ready()
		end, 1.5)

		WaitWhile(function()
			return not context.Cancelled and IsRoundRunning()
		end, 0.6)

		if context.Cancelled or not IsRoundRunning() then
			return true
		end
	end

	DebugLog.Record("RBC", `EndRound(quit={tostring(quit)}) round={GetRound()}`)
	Remotes.Event.RoboBearRoundEnd(quit)
	WaitWhile(function()
		return not context.Cancelled and IsRoundRunning()
	end, 4)

	if context.Cancelled or not IsRoundRunning() then
		return true
	end

	SyncStateFromServer()
	if not IsRoundRunning() then
		return true
	end

	if not quit then
		Remotes.RefreshStat("Totals")
	end
	return false
end

const function SetPromptListeners(enabled: boolean)
	if not enabled then
		Listeners.Disconnect("rbc_quest_sel")
		Listeners.Disconnect("rbc_bee_sel")
		Listeners.Disconnect("rbc_upg_sel")
		Listeners.Disconnect("rbc_round_start")
		Listeners.Disconnect("rbc_round_end")
		Listeners.Disconnect("rbc_end")
		State.RoboBearPendingUntil = nil
		return
	end

	if Listeners.Get("rbc_quest_sel") then
		return
	end

	Listeners.Add(
		"rbc_quest_sel",
		Events.RoboBearQuestSelect.OnClientEvent:Connect(function(options, max_rerolls)
			if not StateConfig.rbc_enabled or not State.Active then
				return
			end
			State.RoboBearPendingUntil = os.clock() + 5
			prompt_seq += 1
			const seq = prompt_seq
			task.spawn(function()
				task.wait(0.45)
				if seq ~= prompt_seq or not StateConfig.rbc_enabled or not State.Active then
					return
				end
				const ok, choice = pcall(Selection.ChooseQuest, options, max_rerolls)
				if not ok or seq ~= prompt_seq or not StateConfig.rbc_enabled then
					return
				end

				if choice == "reroll" then
					State.RoboBearPendingUntil = os.clock() + 5
					Remotes.Event.RoboBearReroll()
				elseif type(choice) == "number" then
					State.RoboBearPendingUntil = os.clock() + 5
					Remotes.Event.RoboBearQuestSelect(choice)
				end
			end)
		end)
	)

	Listeners.Add(
		"rbc_bee_sel",
		Events.RoboBearBeeSelect.OnClientEvent:Connect(function(options)
			if not StateConfig.rbc_enabled or not State.Active then
				return
			end
			State.RoboBearPendingUntil = os.clock() + 5
			prompt_seq += 1
			const seq = prompt_seq
			task.spawn(function()
				task.wait(0.45)
				if seq ~= prompt_seq or not StateConfig.rbc_enabled or not State.Active then
					return
				end
				const ok, choice = pcall(Selection.ChooseBee, options)
				if not ok or seq ~= prompt_seq or not StateConfig.rbc_enabled then
					return
				end

				if choice == "reroll" then
					State.RoboBearPendingUntil = os.clock() + 5
					Remotes.Event.RoboBearReroll()
				elseif type(choice) == "number" then
					State.RoboBearPendingUntil = os.clock() + 5
					Remotes.Event.RoboBearBeeSelect(choice)
				end
			end)
		end)
	)

	Listeners.Add(
		"rbc_upg_sel",
		Events.RoboBearUpgradeSelect.OnClientEvent:Connect(function(options)
			if not StateConfig.rbc_enabled or not State.Active then
				return
			end
			State.RoboBearPendingUntil = os.clock() + 5
			prompt_seq += 1
			const seq = prompt_seq
			task.spawn(function()
				task.wait(0.45)
				if seq ~= prompt_seq or not StateConfig.rbc_enabled or not State.Active then
					return
				end
				pcall(Selection.ProcessUpgrades, options)
			end)
		end)
	)

	Listeners.Add(
		"rbc_round_start",
		Events.RoboBearRoundStart.OnClientEvent:Connect(function()
			State.RoboBearPendingUntil = nil
			DebugLog.Record("RBC", `RoundStart round={GetRound()}`)
		end)
	)

	Listeners.Add(
		"rbc_round_end",
		Events.RoboBearRoundEnd.OnClientEvent:Connect(function()
			State.RoboBearPendingUntil = nil
			DebugLog.Record("RBC", `RoundEnd round={GetRound()}`)
		end)
	)

	Listeners.Add(
		"rbc_end",
		Events.RoboBearChallengeEnd.OnClientEvent:Connect(function()
			State.RoboBearPendingUntil = nil
			DebugLog.Record("RBC", "ChallengeEnd received")
			if not StateConfig.rbc_enabled or not State.Active then
				return
			end
			task.spawn(function()
				task.wait(0.8)
				if not ClaimEndScreenIfOpen() then
					Remotes.Event.RoboBearClaimRewards()
					pcall(Remotes.RoboBearGui.ClosePromptBox)
					pcall(Remotes.MusicPlayer.SetClientOverrideSong, nil)
					handle_cog_amulet()
				end
			end)
		end)
	)
end

return {
	MaterialList = Economy.MaterialList,
	GetActiveChallenge = GetActiveChallenge,
	IsActive = IsActive,
	IsRoundRunning = IsRoundRunning,
	IsDigitalBeeActive = Selection.IsDigitalBeeActive,
	GetRound = GetRound,
	GetBestField = Selection.GetBestField,
	SetPromptListeners = SetPromptListeners,
	ClaimEndScreenIfOpen = ClaimEndScreenIfOpen,
	CloseInfoBoxIfOpen = CloseInfoBoxIfOpen,
	SyncStateFromServer = SyncStateFromServer,
	EndRound = EndRound,
	BuyDrives = Economy.BuyDrives,
	BuyRoboPass = Economy.BuyRoboPass,
	EquipGear = Economy.EquipGear,
	RunDrives = Economy.RunDrives,
	RunMaterials = Economy.RunMaterials,
}
