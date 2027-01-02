-- Plain-text clipboard report formatter for TrackerSnapshot
const Types = require("@s/types")
const Format = require("@s/utils/format")
const FormatNum = Format.FormatNum
const FormatTime = Format.FormatTime

const function BuildTextReport(snap: Types.TrackerSnapshot): string
	const lines: { string } = {
		`=== Atlas Honey & Combo Tracker ({FormatTime(snap.Elapsed)}) ===`,
		`Session Honey: {FormatNum(snap.SessionHoney)} | Est. Tracked: {FormatNum(snap.TotalEstimatedHoney)}`,
		"",
		"-- Top Bees (Est. Honey) --",
	}

	if #snap.Bees == 0 then
		table.insert(lines, "(No bee honey recorded yet)")
	else
		for i = 1, math.min(12, #snap.Bees) do
			const b = snap.Bees[i]
			table.insert(
				lines,
				string.format(
					"%d. %s (x%d): %s (%.1f%%) | %s/bee [IC:%s Bag:%s Dir:%s]",
					i,
					b.Label,
					b.BeeCount,
					FormatNum(b.EstimatedHoney),
					b.SharePct,
					FormatNum(b.AvgPerBee),
					FormatNum(b.InstantHoney),
					FormatNum(b.ConvertedBagHoney),
					FormatNum(b.DirectHoney)
				)
			)
		end
	end

	if #snap.Sources > 0 then
		table.insert(lines, "")
		table.insert(lines, "-- Other Sources / Effects --")
		for i = 1, math.min(8, #snap.Sources) do
			const s = snap.Sources[i]
			table.insert(
				lines,
				string.format("%d. %s: %s (%.1f%%)", i, s.Label, FormatNum(s.EstimatedHoney), s.SharePct)
			)
		end
	end

	table.insert(lines, "")
	table.insert(lines, `-- Active Hive Combos (Total Triggers: {snap.TotalHiveComboTriggers}) --`)
	if #snap.HiveCombos == 0 then
		table.insert(lines, "(No active Hive Combos detected)")
	else
		for _, c in snap.HiveCombos do
			if c.IsConditional then
				table.insert(
					lines,
					string.format("- %s [%s]: %dx (%.1f/m)", c.DisplayName, c.ConditionLabel, c.Triggers, c.RatePerMin)
				)
			else
				table.insert(lines, `- {c.DisplayName} [Always Active]`)
			end
		end
	end

	table.insert(lines, "")
	table.insert(lines, `-- Passives & Ability Combos (Total Triggers: {snap.TotalPassiveTriggers}) --`)
	if #snap.Passives == 0 then
		table.insert(lines, "(No active Passives detected)")
	else
		for _, p in snap.Passives do
			const prog = if p.MaxProgress > 0 then ` ({p.Progress}/{p.MaxProgress})` else ""
			table.insert(lines, string.format("- %s: %dx (%.1f/hr)%s", p.Name, p.Triggers, p.RatePerHr, prog))
		end
	end

	table.insert(lines, "")
	table.insert(
		lines,
		string.format("-- Petals Caught (Total: %d | Avg: %.1f/hr) --", snap.TotalPetalsCaught, snap.PetalsPerHour)
	)
	if #snap.PetalsByColor == 0 then
		table.insert(lines, "(No petals caught yet)")
	else
		for _, pt in snap.PetalsByColor do
			table.insert(
				lines,
				string.format("- %s: %d (%.1f/hr | %.1f%%)", pt.Color, pt.Count, pt.RatePerHr, pt.SharePct)
			)
		end
	end

	return table.concat(lines, "\n")
end

return {
	BuildTextReport = BuildTextReport,
}
