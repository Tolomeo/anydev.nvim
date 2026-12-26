---@diagnostic disable: undefined-global

local fs = require("bee.filesystem")
local furi = require("file-uri")

function export.inspect(value, options)
	options = options or {}

	local maxDepth = options.maxDepth or 3
	local maxTableChildren = options.maxTableChildren or 50
	local maxStringLength = options.maxStringLength or 150

	local function inspect(value, depth, seen)
		local kind = type(value)

		if kind ~= "table" then
			if kind == "string" then
				if #value > maxStringLength then
					value = value:sub(1, maxStringLength) .. "..."
				end

				return string.format("%q", value)
			end

			return tostring(value)
		end

		if seen[value] then
			return "<recursive>"
		end

		if depth >= maxDepth then
			return "<table>"
		end

		seen[value] = true

		local parts = {}
		local count = 0

		for key, child in pairs(value) do
			count = count + 1

			if count <= maxTableChildren then
				parts[#parts + 1] = {
					key = tostring(key),
					value = child,
				}
			end
		end

		table.sort(parts, function(a, b)
			return a.key < b.key
		end)

		local lines = { "{" }

		for _, entry in ipairs(parts) do
			lines[#lines + 1] = string.rep("  ", depth + 1)
				.. entry.key
				.. " = "
				.. inspect(entry.value, depth + 1, seen)
				.. ","
		end

		if count > maxTableChildren then
			lines[#lines + 1] = string.rep("  ", depth + 1)
				.. "... ("
				.. (count - maxTableChildren)
				.. " more children)"
		end

		lines[#lines + 1] = string.rep("  ", depth) .. "}"

		seen[value] = nil

		return table.concat(lines, "\n")
	end

	return inspect(value, 0, {})
end

function export.getLocalPath(uri)
	local file_canonical = fs.canonical(furi.decode(uri)):string()
	local doc_canonical = fs.canonical(DOC):string()
	local relativePath = fs.relative(file_canonical, doc_canonical):string()
	if relativePath == "" or relativePath:sub(1, 2) == ".." then
		-- not under project directory
		return "[FOREIGN] " .. file_canonical
	end
	return relativePath
end

function export.positionOf(rowcol)
	return type(rowcol) == "table" and guide.positionOf(rowcol[1], rowcol[2]) or -1
end

function export.documentationOf(source)
	local ok, desc = pcall(getDesc, source)
	return ok and desc or ""
end

function export.sortDoc(a, b)
	if a.name ~= b.name then
		return a.name < b.name
	end

	if a.origin.location.file ~= b.origin.location.file then
		return a.origin.location.file < b.origin.location.file
	end

	return export.positionOf(a.origin.location.start) < export.positionOf(b.origin.location.start)
end

export.makeTypeObject = setmetatable({}, {
	__index = function(_, k)
		return function()
			print('MakeInferObject error: no type "' .. k .. '"')
		end
	end,
})

local vm = require("vm")
local guide = require("parser.guide")

local function isBuiltin(source)
	local uri = guide.getUri(source)
	if not uri or uri == "" then
		return false
	end

	local path = fs.canonical(furi.decode(uri)):string()
	local meta = fs.canonical(METAPATH):string()
	local relative = fs.relative(path, meta):string()

	return relative ~= ".." and relative:sub(1, 3) ~= "../" and relative:sub(1, 3) ~= "..\\"
end

local function isMeta(source)
	local uri = guide.getUri(source)
	return uri ~= nil and uri ~= "" and vm.isMetaFile(uri)
end

local function isFunctionScoped(source)
	local parent = guide.getParentFunction(source)
	return parent ~= nil and parent.type == "function"
end

export.variableMetaObject = function(source, meta)
	meta = meta or {}

	local visibility = vm.getVisibleType(source)

	table.insert(meta, visibility)

	if vm.isAsync(source, true) then
		table.insert(meta, "async")
	end

	if vm.getDeprecated(source) then
		table.insert(meta, "deprecated")
	end

	return meta
end

export.typeMetaObject = function(source, meta)
	meta = meta or {}

	local visibility = vm.getVisibleType(source)

	for _, attr in ipairs({ "private", "protected", "package", "public" }) do
		if vm.docHasAttr(source, attr) then
			visibility = attr
			break
		end
	end

	table.insert(meta, visibility)

	if vm.docHasAttr(source, "async") then
		table.insert(meta, "async")
	end

	if vm.docHasAttr(source, "deprecated") then
		table.insert(meta, "deprecated")
	end

	return meta
end

local builtin = {
	["nil"] = function()
		return { kind = "builtin", value = "nil" }
	end,
	unknown = function()
		return { kind = "builtin", value = "unknown" }
	end,
	any = function()
		return { kind = "builtin", value = "any" }
	end,
	boolean = function()
		return { kind = "builtin", value = "boolean" }
	end,
	string = function()
		return { kind = "builtin", value = "string" }
	end,
	number = function()
		return { kind = "builtin", value = "number" }
	end,
	integer = function()
		return { kind = "builtin", value = "integer" }
	end,
	table = function()
		return { kind = "builtin", value = "table" }
	end,
	["function"] = function()
		return { kind = "builtin", value = "function" }
	end,
}

local function optional(type)
	return {
		kind = "optional",
		type = type,
	}
end

local function union(types)
	return {
		kind = "union",
		types = types,
	}
end

export.makeTypeObject["nil"] = builtin["nil"]

export.makeTypeObject["any"] = builtin.any

export.makeTypeObject["boolean"] = builtin.boolean

export.makeTypeObject["string"] = builtin.string

export.makeTypeObject["number"] = builtin.number

export.makeTypeObject["integer"] = builtin.integer

export.makeTypeObject["global"] = function(source)
	if source.cate ~= "type" then
		error("ERROR: trying to extract the type from a value is not supported")
	end

	if builtin[source.name] then
		return builtin[source.name]()
	else
		return {
			kind = "typereference",
			value = source.name,
		}
	end
end

export.makeTypeObject["table"] = function(source, uri)
	local docs = source.bindDocs

	if docs then
		for _, doc in ipairs(docs) do
			if doc.type == "doc.enum" then
				--TODO: CALCULATE META? CALCULATE OPTIONAL?
				local meta = { "public" }
				local infer = {
					type = {
						kind = "typereference",
						value = doc.enum[1],
					},
					view = doc.enum[1],
				}
				--
				local fields = {}
				for _, field in ipairs(vm.getFields(source)) do
					local fieldDocumentation = export.documentationOf(field)

					if field.type == "tablefield" then
						local kind = "property"
						local name = field.field[1]
						table.insert(
							fields,
							{ kind = kind, documentation = fieldDocumentation, name = name, meta = meta, infer = infer }
						)
						goto continue
					end

					if field.type == "tableindex" then
						local kind
						if field.index.type == "string" then
							kind = "property"
						else
							kind = "index"
						end
						local name = field.index[1]
						table.insert(
							fields,
							{ kind = kind, documentation = fieldDocumentation, name = name, meta = meta, infer = infer }
						)
						goto continue
					end

					error(
						string.format("MakeDocObject['table'] error: unsupported enum field of type '%s'", field.type)
					)

					::continue::
				end

				return {
					kind = "table",
					fields = fields,
				}
			end
		end
	end

	-- TODO: what is this? is this `{...}`?
	--[[ if #source == 1 and source[1].type == "varargs" then
		local node = vm.getInfer(source[1]):view(uri)
		return ("%s[]"):format(node)
	end ]]

	return builtin.table()
end

export.makeTypeObject["function"] = function(source, uri)
	-- TODO: what is this?
	--[[ local parent = source.parent
		if guide.isAssign(parent) then
			infer._hasFunctionDef = true
		end ]]

	local generics = {}

	--Forcing sign calculation
	local sign = vm.getSign(source)

	if sign then
		for _, docGeneric in ipairs(sign.docGeneric) do
			for _, generic in ipairs(docGeneric.generics) do
				local name = generic.generic[1]
				local constraints = {}

				if generic.extends then
					for _, genericTypeConstraint in ipairs(generic.extends.types) do
						local constraintType = export.inferObject({ genericTypeConstraint })
						table.insert(constraints, constraintType)
					end
				end

				table.insert(generics, { name = name, constraints = constraints })
			end
		end
	end

	local arguments = {}

	for _, arg in ipairs(source.args) do
		local name = arg[1]
		local documentation = arg.bindDocs
				and arg.bindDocs[1]
				and arg.bindDocs[1].comment
				and getDesc(arg.bindDocs[1].comment)
			or ""

		local argType = export.inferObject({ arg }, function(_, _, view)
			return view == "table" and builtin.table() or nil
		end)

		table.insert(arguments, { name = name, documentation = documentation, infer = argType })
	end

	local returns = {}
	local _, _, returnsCount = vm.countReturnsOfFunction(source)

	for i = 1, returnsCount do
		local ret = vm.getReturnOfFunction(source, i)

		assert(ret ~= nil, "ERROR: could not infer return type")

		local name = ret.name or ""
		local documentation = ret.comment and getDesc(ret.comment) or ""
		local retType = export.inferObject({ ret }, function(_, _, view)
			return (view == "table" and not ret.comment) and builtin.table() or nil
		end)

		table.insert(returns, { name = name, documentation = documentation, infer = retType })
	end

	local overloads = {}
	local docs = source.bindDocs

	if docs then
		for _, doc in ipairs(docs) do
			if doc.type == "doc.overload" then
				local documentation = doc.comment and getDesc(doc.comment) or ""
				local overloadType = export.makeTypeObject[doc.overload.type](doc.overload, uri)

				table.insert(overloads, { documentation = documentation, type = overloadType })
			end
		end
	end

	return {
		kind = "function",
		generics = generics,
		arguments = arguments,
		returns = returns,
		overloads = overloads,
	}
end

export.makeTypeObject["doc.type"] = function(source, uri)
	local types = {}
	for _, type_ in ipairs(source.types) do
		types[#types + 1] = export.makeTypeObject[type_.type](type_, uri)
	end

	if #types == 1 then
		return types[1]
	else
		return {
			kind = "union",
			types = types,
		}
	end
end

export.makeTypeObject["doc.type.name"] = function(source, uri)
	--[[ local generics = {}

	for i, sign in ipairs(source.signs or {}) do
		generics[i] = export.makeInferObject(sign, uri)
	end ]]

	local value = source[1]

	if builtin[value] then
		return builtin[value]()
	else
		return {
			kind = "typereference",
			value = value,
		}
	end
end

export.makeTypeObject["generic"] = function(source, uri)
	local inferObject = export.inferObject({ source.proto })
	return inferObject.type
end

export.makeTypeObject["doc.generic.name"] = function(source, uri)
	return {
		kind = "genericreference",
		value = source[1],
	}
end

export.makeTypeObject["doc.type.array"] = function(source, uri)
	local items = export.inferObject({ source.node })
	return {
		kind = "array",
		items = items.type,
	}
end

export.makeTypeObject["doc.type.sign"] = function(source, uri)
	local base = export.makeTypeObject[source.node.type](source.node)

	local arguments = {}
	for i, sign in ipairs(source.signs or {}) do
		arguments[i] = export.makeTypeObject[sign.type](sign, uri)
	end

	return {
		kind = "typegenericreference",
		base = base,
		arguments = arguments,
	}
end

export.makeTypeObject["doc.type.table"] = function(source, uri)
	local fields = {}
	local meta = { "public" }

	for i, field in ipairs(source.fields) do
		local name
		local kind

		--TODO: tables could be indexed with other tables
		if source.isTuple then
			kind = "index"
			name = ("%d"):format(i)
		elseif field.name.type == "doc.type" then
			kind = "index"
			name = ("%s"):format(vm.getInfer(field.name):view(uri))
		elseif type(field.name[1]) == "string" then
			kind = "property"
			name = field.name[1]
		else
			print("MakeInferObject['doc.type.table'] error: unsupported field key type")
			goto continue
		end

		local documentation = ""
		local fieldType = export.inferObject({ field })

		table.insert(
			fields,
			{ kind = kind, name = name, documentation = documentation, meta = meta, infer = fieldType }
		)

		::continue::
	end

	return {
		kind = "table",
		fields = fields,
	}
end

export.makeTypeObject["doc.type.string"] = function(source, uri)
	return {
		kind = "stringliteral",
		value = util.viewString(source[1], source[2]),
	}
end

export.makeTypeObject["doc.type.boolean"] = function(source, uri)
	return {
		kind = "booleanliteral",
		value = ("%q"):format(source[1]),
	}
end

export.makeTypeObject["doc.type.integer"] = function(source, uri)
	return {
		kind = "numericliteral",
		value = ("%q"):format(source[1]),
	}
end

export.makeTypeObject["doc.type.code"] = function(source, uri)
	print("MakeInferObject['doc.type.code'] error: unsupported")
	return nil
end

export.makeTypeObject["doc.type.function"] = function(source, uri)
	local generics = {}

	--Forcing sign calculation
	local sign = vm.getSign(source)

	--TODO: does this work?
	--This was copied as is from makeInferObject["function"]
	--When that was done, this had no effect on the output
	if sign then
		for _, docGeneric in ipairs(sign.docGeneric) do
			for _, generic in ipairs(docGeneric.generics) do
				local name = generic.generic[1]
				local constraints = {}

				if generic.extends then
					for _, genericTypeConstraint in ipairs(generic.extends.types) do
						local constraintInfer = export.inferObject({ genericTypeConstraint })
						table.insert(constraints, constraintInfer)
					end
				end

				table.insert(generics, { name = name, constraints = constraints })
			end
		end
	end

	local arguments = {}

	for _, arg in ipairs(source.args) do
		local name = arg.name[1]
		--[[ local argType, argInfer = export.inferObject({ arg }, function(_, _, view)
			return view == "table" and builtin.table() or nil
		end) ]]
		local argType = export.inferObject({ arg })

		table.insert(arguments, { name = name, infer = argType })
	end

	local returns = {}

	for _, ret in ipairs(source.returns) do
		local name = ret.name and ret.name[1] or ""
		--[[ local retType = export.inferObject({ ret }, function(_, _, view)
			return view == "table" and builtins.table() or nil
		end) ]]
		local retType = export.inferObject({ ret })

		table.insert(returns, { name = name, infer = retType })
	end

	return {
		kind = "function",
		generics = generics,
		arguments = arguments,
		returns = returns,
		overloads = {},
	}
end

export.makeTypeObject["doc.field.name"] = function(source, uri)
	return vm.viewKey(source, uri)
end

function export.inferObject(sources, resolveType)
	resolveType = resolveType or function()
		return nil
	end

	local wsRootUri = ws.rootUri

	for _, source in ipairs(sources) do
		local infer = vm.getInfer(source)
		local view = infer:view(wsRootUri)
		local isOptional = infer.node:isOptional()

		if view == "any" then
			local any = builtin.any()
			local type = isOptional and optional(any) or any
			return { view = view, type = type }, infer, source
		end

		local typeNodes = {}

		for typeNode in infer.node:eachObject() do
			if typeNode.hideView then
				goto continue
			end

			local typeNodeView = vm.viewObject(typeNode, wsRootUri)

			if typeNodeView then
				typeNodes[typeNodeView] = typeNode
			end

			::continue::
		end

		local types = {}
		local subViews = infer:getSubViews(wsRootUri) or {}

		for _, subView in ipairs(subViews) do
			local resolvedType = resolveType(source, typeNodes[subView], subView)

			if resolvedType then
				table.insert(types, resolvedType)
				goto continue
			end

			if subView == "table" then
				local fields = export.fieldsObject(source)

				if #fields == 0 then
					table.insert(types, builtin.table())
					goto continue
				end

				table.insert(types, { kind = "table", fields = fields })
			else
				local typeNode = typeNodes[subView]
				local nodeType = typeNode and export.makeTypeObject[typeNode.type](typeNode, wsRootUri) or nil

				if not nodeType then
					goto continue
				end

				table.insert(types, nodeType)
			end

			::continue::
		end

		if #types == 1 then
			local type = isOptional and optional(types[1]) or types[1]
			return { view = view, type = type }, infer, source
		elseif #types > 1 then
			local type = isOptional and optional(union(types)) or union(types)
			return { view = view, type = type }, infer, source
		end
	end

	local type = builtin.unknown()
	return { view = "unknown", type = type }, nil, nil
end

export.fieldsObject = function(source)
	local vmFields = vm.getFields(source) or {}

	for i = #vmFields, 1, -1 do
		--NOTE: excluding definitions coming from function bodies
		--excludes potentially valuable information, for example vim.snippet._session is skipped
		--TODO: evaluate a better approach
		if isBuiltin(vmFields[i]) or isFunctionScoped(vmFields[i]) then
			table.remove(vmFields, i)
		end
	end

	local fieldSourceGroups = {}

	for _, fieldSource in ipairs(vmFields) do
		local fieldDoc = export.documentObject(fieldSource)

		if not fieldDoc then
			goto continue
		end

		local fieldName = fieldDoc.name

		if not fieldSourceGroups[fieldName] then
			fieldSourceGroups[fieldName] = {}
		end

		do
			table.insert(fieldSourceGroups[fieldName], { fieldSource, fieldDoc })
		end

		::continue::
	end

	--[[ for fieldName, fieldSources in pairs(fieldSourceGroups) do
		local duplicates = {}

		for fieldSource, _ in pairs(fieldSources) do
			table.insert(duplicates, fieldSource)
		end

		if #duplicates > 1 then
			print(string.format("Field '%s' has %d sources", fieldName, #duplicates))

			local node = vm.createNode()

			for _, duplicateSource in ipairs(duplicates) do
				node:merge(vm.compileNode(duplicateSource))
			end

			print(vm.getInfer(node):view())
		end
	end ]]

	local fields = {}

	for name, groupedSources in pairs(fieldSourceGroups) do
		local metaSources = {}
		for _, fieldSource in ipairs(groupedSources) do
			if isMeta(fieldSource[1]) then
				table.insert(metaSources, fieldSource)
			end
		end

		local fieldSources = #metaSources > 0 and metaSources or groupedSources

		if #fieldSources == 1 then
			table.insert(fields, fieldSources[1][2])
			goto continue
		end

		print(string.format("FieldsObject warning: '%s' has %d sources.", name, #fieldSources))
		print("That is currently unsupported and the first will be taken only.")

		local fieldDocs = {}
		for _, fieldSource in ipairs(fieldSources) do
			table.insert(fieldDocs, fieldSource[2])
		end

		table.sort(fieldDocs, export.sortDoc)

		for index, duplicate in ipairs(fieldDocs) do
			print(
				index,
				string.format(
					"%s:%d:%d",
					duplicate.origin.location.file,
					duplicate.origin.location.start[1],
					duplicate.origin.location.start[2]
				)
			)
		end

		table.insert(fields, fieldDocs[1])

		::continue::
	end

	table.sort(fields, export.sortDoc)

	return fields
end

function export.documentObject(source)
	local origin = export.originOf(source)
	return export.makeDocObject[origin.type](source, origin)
end

export.makeDocObject = setmetatable({}, {
	__index = function(t, k)
		return function()
			print('MakeDocObject error: no type "' .. k .. '"')
		end
	end,
})

function export.originOf(source)
	return {
		category = source.cate,
		type = source.type,
		location = {
			file = export.getLocalPath(guide.getUri(source)),
			start = source.start and { guide.rowColOf(source.start) },
			finish = source.finish and { guide.rowColOf(source.finish) },
		},
	}
end

export.makeDocObject["variable"] = function(source, origin)
	local definitions = vm.getDefs(source)

	assert(
		#definitions == 1,
		string.format("Global '%s' with an unexpected number of definitions received", source.name)
	)

	local definition = definitions[1]

	local kind = origin.category
	local doc = export.documentObject(definition)

	return util.tableMerge(doc, { kind = kind })
end

local types = {
	["doc.class"] = true,
	["doc.alias"] = true,
	["doc.enum"] = true,
}

export.makeDocObject["type"] = function(source, origin)
	if isBuiltin(source) then
		return nil
	end

	local definitions = vm.getDefs(source)

	--TODO: return and alias of any in case there are not defs?
	--This is currently only triggered by a 'Dict' type, which is found in a comment as a help tag
	--and mistaken by the lsp for an alias enum member
	if #definitions == 0 then
		print(string.format("MakeDocObject['type'] warning: received source with no definitions."))
		print(
			string.format(
				"%s:%d:%d",
				origin.location.file,
				origin.location.start and origin.location.start[1] or -1,
				origin.location.start and origin.location.start[2] or -1
			)
		)
		print("The symbol will be skipped.")
		return nil
	elseif #definitions > 1 then
		print(string.format("MakeDocObject['type'] warning: received source with %s definitions.", #definitions))
		for index, definition in ipairs(definitions) do
			local duplicate = export.originOf(definition)
			print(
				index,
				string.format(
					"%s:%d:%d",
					duplicate.location.file,
					duplicate.location.start and duplicate.location.start[1] or -1,
					duplicate.location.start and duplicate.location.start[2] or -1
				)
			)
		end
		print("That is currently unsupported and the first will be taken only.")
	end

	local definition = definitions[1]

	if types[definition.type] then
		return export.documentObject(definition)
	end

	print(
		string.format("MakeDocObject['type] warning: received an unsupported definition of type '%s'", definition.type)
	)
	print(
		string.format(
			"The definition was found at %s:%d:%d",
			origin.location.file,
			origin.location.start and origin.location.start[1] or -1,
			origin.location.start and origin.location.start[2] or -1
		)
	)
	print("The symbol will be skipped.")

	return nil
end

export.makeDocObject["global"] = function(source, origin)
	return export.makeDocObject[source.cate](source, origin)
end

export.makeDocObject["setfield"] = function(source, origin)
	local doc = {
		origin = origin,
	}

	local field = source.field
	local value = source.value

	if field[1] == "__index" then
		print(
			string.format(
				"MakeDocObject['setfield'] warning: skipping '__index' metamethod, found at '%s:%d:%d'",
				origin.location.file,
				origin.location.start[1],
				origin.location.start[2]
			)
		)
		return nil
	end

	doc.kind = "property"
	doc.documentation = export.documentationOf(source)
	doc.name = field[1]
	doc.meta = export.variableMetaObject(source)
	doc.infer = export.inferObject({ field, value })

	return doc
end

export.makeDocObject["getfield"] = function(source, origin)
	print(
		string.format(
			"MakeDocObject['getfield'] warning: skipping '%s', found at %s:%d:%d",
			source._variableNode.id,
			origin.location.file,
			origin.location.start[1],
			origin.location.start[2]
		)
	)
end

export.makeDocObject["setmethod"] = function(source, origin)
	local doc = {
		origin = origin,
	}

	local method = source.method

	doc.kind = "property"
	doc.documentation = export.documentationOf(source)
	doc.name = method[1]
	doc.meta = export.variableMetaObject(source, { "method" })
	doc.infer = export.inferObject({ method })

	return doc
end

export.makeDocObject["setindex"] = function(source, origin)
	local doc = {
		origin = origin,
	}

	local index = source.index
	local value = source.value

	--TODO: tables could be indexed with other tables as well
	if index.type == "string" then
		doc.kind = "property"
	else
		doc.kind = "index"
	end
	doc.documentation = export.documentationOf(source)
	doc.name = index[1]
	doc.meta = export.variableMetaObject(source)
	doc.infer = export.inferObject({ value })

	return doc
end

export.makeDocObject["tablefield"] = function(source, origin)
	local doc = {
		origin = origin,
	}

	local field = source.field
	local value = source.value

	doc.kind = "property"
	doc.documentation = export.documentationOf(source)
	doc.name = field[1]
	doc.meta = export.variableMetaObject(source)
	doc.infer = export.inferObject({ field, value })

	return doc
end

export.makeDocObject["tableindex"] = function(source, origin)
	local doc = {
		origin = origin,
	}

	local index = source.index
	local value = source.value

	--TODO: tables could be indexed with other tables as well
	if index.type == "string" then
		doc.kind = "property"
	else
		doc.kind = "index"
	end
	doc.documentation = export.documentationOf(source)
	doc.name = index[1]
	doc.meta = export.variableMetaObject(source)
	doc.infer = export.inferObject({ index, value })

	return doc
end

--TODO: extends (parents)
export.makeDocObject["doc.class"] = function(source, origin)
	local doc = {
		origin = origin,
	}

	local class = source.class

	doc.kind = "class"
	doc.documentation = export.documentationOf(source)
	doc.name = class[1]
	doc.meta = export.typeMetaObject(source)
	doc.fields = export.fieldsObject(source)

	return doc
end

export.makeDocObject["doc.field"] = function(source, origin)
	local doc = {
		origin = origin,
	}

	local field = source.field
	local extends = source.extends

	if field.type == "doc.field.name" then
		doc.kind = "property"
		doc.name = field[1]
	else
		doc.kind = "index"
		doc.name = ("%s"):format(vm.getInfer(field):view(ws.rootUri))
	end
	doc.documentation = export.documentationOf(source)
	doc.meta = export.typeMetaObject(source)
	doc.infer = export.inferObject({ extends })

	return doc
end

--TODO: GENERIC constraints
export.makeDocObject["doc.alias"] = function(source, origin)
	local doc = {
		origin = origin,
	}

	local alias = source.alias
	local extends = source.extends
	local signs = source.signs or {}

	local generics = {}
	for _, sign in ipairs(signs) do
		table.insert(generics, { name = sign[1], constraints = {} })
	end

	doc.kind = "alias"
	doc.documentation = export.documentationOf(source)
	doc.name = alias[1]
	doc.meta = export.typeMetaObject(source)
	doc.infer = export.inferObject({ extends })
	doc.generics = generics

	return doc
end

export.makeDocObject["doc.enum"] = function(source, origin)
	local doc = {
		origin = origin,
	}

	local enum = source.enum
	local bindSource = source.bindSource

	--Luals doesn't allow for any type of additional annotations to occour between @enum and the table it refers to
	--If such case happens, luals is not able to retrieve the enums source and bindSource won't be found
	--That currently happens only with an unused enum vim.lsp.protocol.Methods
	--TODO: REMOVE? it doesn't look like this should be a responsibility of the exporter to patch user errors or luals inconsistencies
	if not bindSource then
		print(
			string.format(
				"MakeDocObject['doc.enum'] warning: received a enum named '%s' with no enum sources detected.",
				enum[1]
			)
		)
		print(
			string.format(
				"The enum annotation was found at %s:%d:%d",
				origin.location.file,
				origin.location.start[1],
				origin.location.start[2]
			)
		)

		doc.kind = "alias"
		doc.documentation = export.documentationOf(source)
		doc.name = enum[1]
		doc.meta = export.typeMetaObject(source)
		doc.infer = {
			view = "any",
			type = builtin.any(),
		}
		doc.generics = {}

		return doc
	end

	local fields = {}
	for _, field in ipairs(bindSource or {}) do
		local fieldType = export.makeTypeObject[field.value.type](field.value)
		local fieldValue = type(field.value) == "string" and field.value or string.format("%s", field.value[1])
		local fieldDocumentation = export.documentationOf(field)

		if field.type == "tablefield" then
			local kind = "property"
			local name = type(field.field[1]) == "string" and field.field[1] or string.format("%d", field.field[1])

			table.insert(
				fields,
				{ kind = kind, documentation = fieldDocumentation, name = name, type = fieldType, value = fieldValue }
			)
			goto continue
		end

		if field.type == "tableindex" then
			local kind
			if field.index.type == "string" then
				kind = "property"
			else
				kind = "index"
			end
			local name = type(field.index[1]) == "string" and field.index[1] or string.format("%d", field.index[1])

			table.insert(
				fields,
				{ kind = kind, documentation = fieldDocumentation, name = name, type = fieldType, value = fieldValue }
			)
			goto continue
		end

		error(string.format("MakeDocObject['doc.enum'] error: field unsupported field type in enum '%s'", enum[1]))

		::continue::
	end

	doc.kind = "enumerator"
	doc.documentation = export.documentationOf(source)
	doc.name = enum[1]
	doc.meta = export.variableMetaObject(source)
	doc.fields = fields

	return doc
end

--TODO: "vim" from input to the exporter, so it is possible to export something else
function export.gatherGlobals()
	-- Adding a new line after "Loading documents ..." in cli output
	print("")

	local globals = { vm.getGlobal("variable", "vim") }

	for _, typeGlobal in ipairs(vm.getGlobals("type")) do
		table.insert(globals, typeGlobal)
	end

	return globals
end

function export.makeDocs(globals, callback)
	local docs = {}
	for i, globalVar in ipairs(globals) do
		table.insert(docs, export.documentObject(globalVar))
		callback(i, #globals)
	end
	table.sort(docs, export.sortDoc)
	return docs
end

function export.getLualsConfig()
	return nil
end

export.serializeAndExport = function(docs, outputDir)
	print("")

	local old_jsonb_supportSparseArray = jsonb.supportSparseArray
	jsonb.supportSparseArray = true

	local variablesPath = outputDir
	local typesPath = outputDir .. "/type"

	--export all docs  to json

	--[[ local jsonPath = outputDir .. "/doc.json"
	local ok, err = util.saveFile(jsonPath, jsonb.beautify(docs))

	if not ok then
		return false, { jsonPath }, { err }
	end ]]

	--export variable docs to json

	local function getJsonDocs(parent, prefix)
		local parentName = prefix or parent.name

		local jsons = { { name = parentName, doc = parent } }

		if parent.infer.type.kind ~= "table" then
			return jsons
		end

		for i = #parent.infer.type.fields, 1, -1 do
			local field = parent.infer.type.fields[i]

			if field.infer.type.kind ~= "table" then
				goto continue
			end

			local childName = string.format("%s.%s", parentName, field.name)
			local child = table.remove(parent.infer.type.fields, i)

			for _, childChild in ipairs(getJsonDocs(child, childName)) do
				table.insert(jsons, childChild)
			end

			::continue::
		end

		return jsons
	end

	local paths = {}

	local variableJsons = {}
	for i = 1, #docs do
		local doc = docs[i]
		if doc.kind == "variable" then
			for _, jsonDoc in ipairs(getJsonDocs(doc)) do
				table.insert(variableJsons, jsonDoc)
			end
		end
	end

	for _, variableJson in ipairs(variableJsons) do
		local variableJsonPath = variablesPath .. "/" .. variableJson.name .. ".json"
		local variableOk, variableJsonErr = util.saveFile(variableJsonPath, jsonb.beautify(variableJson.doc))

		if not variableOk then
			return false, { variableJsonPath }, { variableJsonErr }
		end

		table.insert(paths, variableJsonPath)
	end

	--export type docs to json

	local typeJsons = {}
	for i = 1, #docs do
		local doc = docs[i]
		if doc.kind == "class" or doc.kind == "alias" or doc.kind == "enumerator" then
			table.insert(typeJsons, doc)
		end
	end

	for i = 1, #typeJsons do
		local typeJson = typeJsons[i]
		local typeJsonPath = typesPath .. "/" .. typeJson.name .. ".json"

		local typeOk, typeErr = util.saveFile(typeJsonPath, jsonb.beautify(typeJson))

		if not typeOk then
			return false, { typeJsonPath }, { typeErr }
		end

		table.insert(paths, typeJsonPath)
	end

	jsonb.supportSparseArray = old_jsonb_supportSparseArray
	return true, paths
end

return export
