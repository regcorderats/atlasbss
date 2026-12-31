export type ConvertMethod = {
	read Name: string,
	read Title: string,
}

const Methods: { ConvertMethod } = {
	{ Name = "snowflake", Title = "Snowflake" },
	{ Name = "coconut", Title = "Coconut" },
	{ Name = "honey_wreath", Title = "Honey Wreath" },
	{ Name = "micro_converter", Title = "Micro Converter" },
	{ Name = "ticket_converters", Title = "Ticket Converters" },
	{ Name = "hive", Title = "Convert At Hive" },
}

const names: { string } = {}
for _, method in Methods do
	table.insert(names, method.Name)
end

const function Parse(value: string): { string }
	const order: { string } = {}

	for name in string.gmatch(value, "[^,]+") do
		if table.find(names, name) and not table.find(order, name) then
			table.insert(order, name)
		end
	end

	for i, name in names do
		if not table.find(order, name) then
			const previous = if i > 1 then table.find(order, names[i - 1]) else nil
			table.insert(order, (previous or 0) + 1, name)
		end
	end

	return order
end

return {
	Methods = Methods,
	Default = table.concat(names, ","),
	Parse = Parse,
}
