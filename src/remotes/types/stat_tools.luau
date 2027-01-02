const Types = require("@s/types")

export type StatTools = {
	CountBees: (data: Types.ClientStatCache?, filter: unknown?) -> number,
	CheckReqs: (data: Types.ClientStatCache?, requirements: { Types.StatReq }) -> boolean,
	GetTotalPlaytime: (data: Types.ClientStatCache?, include_offline: boolean?) -> number?,
	GetBeeFile: (data: Types.ClientStatCache?, col: any, row: any) -> any?,
	GetActiveRoboBearChallenge: (data: Types.ClientStatCache?) -> any?,
	CheckIfRoboBearChallengeIsActive: (data: Types.ClientStatCache?) -> boolean,
	CheckIfRoboBearChallengeRoundIsRunning: (data: Types.ClientStatCache?) -> boolean,
	GetRoboBearChallengeRound: (data: Types.ClientStatCache?) -> number?,
	GetDiscoveredGiftedTypesCount: (data: Types.ClientStatCache?) -> number,
}
