export type PuffLootItem = {
	read Key: string,
	read Name: string,
	read Default: boolean?,
}

export type PuffLootGroup = {
	read Title: string,
	read Items: { PuffLootItem },
}

const Groups: { PuffLootGroup } = {
	{
		Title = "Waxes & Rare",
		Items = {
			{ Key = "Turpentine", Name = "Turpentine", Default = true },
			{ Key = "SwirledWax", Name = "Swirled Wax", Default = true },
			{ Key = "CausticWax", Name = "Caustic Wax", Default = true },
			{ Key = "HardWax", Name = "Hard Wax", Default = true },
			{ Key = "SoftWax", Name = "Soft Wax", Default = true },
			{ Key = "StarTreat", Name = "Star Treat", Default = true },
			{ Key = "StarJelly", Name = "Star Jelly", Default = true },
			{ Key = "AtomicTreat", Name = "Atomic Treat", Default = true },
			{ Key = "SuperSmoothie", Name = "Super Smoothie", Default = true },
			{ Key = "PurplePotion", Name = "Purple Potion", Default = true },
			{ Key = "TropicalDrink", Name = "Tropical Drink", Default = true },
			{ Key = "Glitter", Name = "Glitter", Default = true },
			{ Key = "Glue", Name = "Glue", Default = true },
			{ Key = "Oil", Name = "Oil", Default = true },
			{ Key = "Enzymes", Name = "Enzymes", Default = true },
			{ Key = "RedExtract", Name = "Red Extract", Default = true },
			{ Key = "BlueExtract", Name = "Blue Extract", Default = true },
			{ Key = "MarshmallowBee", Name = "Marshmallow Bee", Default = true },
		},
	},
	{
		Title = "Items & Dice",
		Items = {
			{ Key = "Ticket", Name = "Ticket", Default = true },
			{ Key = "LoadedDice", Name = "Loaded Dice", Default = true },
			{ Key = "SmoothDice", Name = "Smooth Dice", Default = true },
			{ Key = "FieldDice", Name = "Field Dice", Default = true },
			{ Key = "FestiveBean", Name = "Festive Bean", Default = true },
			{ Key = "MagicBean", Name = "Magic Bean", Default = true },
			{ Key = "CloudVial", Name = "Cloud Vial", Default = true },
			{ Key = "Micro-Converter", Name = "Micro-Converter", Default = true },
			{ Key = "GingerbreadBear", Name = "Gingerbread Bear", Default = true },
			{ Key = "Snowflake", Name = "Snowflake" },
			{ Key = "BlackBalloon", Name = "Black Balloon", Default = true },
			{ Key = "WhiteBalloon", Name = "White Balloon", Default = true },
			{ Key = "RedBalloon", Name = "Red Balloon", Default = true },
			{ Key = "PinkBalloon", Name = "Pink Balloon", Default = true },
			{ Key = "JellyBeans", Name = "Jelly Beans" },
			{ Key = "Honeysuckle", Name = "Honeysuckle" },
			{ Key = "Whirligig", Name = "Whirligig" },
			{ Key = "RoyalJelly", Name = "Royal Jelly" },
			{ Key = "Gumdrops", Name = "Gumdrops" },
		},
	},
	{
		Title = "Berries & Treats",
		Items = {
			{ Key = "Neonberry", Name = "Neonberry", Default = true },
			{ Key = "Bitterberry", Name = "Bitterberry", Default = true },
			{ Key = "MoonCharm", Name = "Moon Charm", Default = true },
			{ Key = "Coconut", Name = "Coconut" },
			{ Key = "SunflowerSeed", Name = "Sunflower Seed" },
			{ Key = "Strawberry", Name = "Strawberry" },
			{ Key = "Pineapple", Name = "Pineapple" },
			{ Key = "Blueberry", Name = "Blueberry" },
			{ Key = "Treat", Name = "Treat" },
		},
	},
	{
		Title = "Eggs & Stickers",
		Items = {
			{ Key = "Sticker", Name = "Stickers & Hive Skins", Default = true },
			{ Key = "Beequip", Name = "Beequips", Default = true },
			{ Key = "GiftedMythic", Name = "Gifted Mythic Egg", Default = true },
			{ Key = "GiftedDiamond", Name = "Gifted Diamond Egg", Default = true },
			{ Key = "GiftedGold", Name = "Gifted Gold Egg", Default = true },
			{ Key = "GiftedSilver", Name = "Gifted Silver Egg", Default = true },
			{ Key = "Mythic", Name = "Mythic Egg", Default = true },
			{ Key = "Diamond", Name = "Diamond Egg", Default = true },
			{ Key = "Gold", Name = "Gold Egg", Default = true },
			{ Key = "Silver", Name = "Silver Egg", Default = true },
		},
	},
}

const Defaults: { [string]: boolean? } = {}
for _, group in Groups do
	for _, item in group.Items do
		if item.Default then
			Defaults[item.Key] = true
		end
	end
end

return {
	Groups = Groups,
	Defaults = Defaults,
}
