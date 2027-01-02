export type DiceAlertData = {
	read Text: string,
	read Time: number,
}

export type AlertsState = {
	CorruptedField: string?,
	GummyBee: number?,
	GummyBeaconField: string?,
	GummyBeaconEnd: number?,
	LastDiceAlert: DiceAlertData?,
}

return nil
