---@diagnostic disable: undefined-global

local fs = require("bee.filesystem")
local furi = require("file-uri")

local debug = false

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

function export.sortDoc(a, b)
	if a.name ~= b.name then
		return a.name < b.name
	end

	if a.location.file ~= b.location.file then
		return a.location.file < b.location.file
	end

	return export.positionOf(a.location.start) < export.positionOf(b.location.start)
end

--[[ export.makeDocObject["doc.field.name"] = function(source, obj, has_seen)
	obj["[1]"] = export.documentObject(source[1], has_seen)
	obj.view = source[1]
end ]]

-- export.makeDocObject["doc.type.arg.name"] = export.makeDocObject["doc.field.name"]

--[[ export.makeDocObject["doc.type.function"] = function(source, obj, has_seen)
	obj.args = export.documentObject(source.args, has_seen)
	obj.returns = export.documentObject(source.returns, has_seen)
end ]]

--[[ export.makeDocObject["doc.type.table"] = function(source, obj, has_seen)
	obj.fields = export.documentObject(source.fields, has_seen)
end ]]

--[[ export.makeDocObject["funcargs"] = function(source, obj, has_seen)
	local objs = {} --make a pure numerical array
	for i, child in ipairs(source) do
		objs[i] = export.documentObject(child, has_seen)
	end
	return objs
end ]]

--[[ export.makeDocObject["function"] = function(source, obj, has_seen)
	obj.args = export.documentObject(source.args, has_seen)
	obj.view = getLabel(source, source.parent.type == "setmethod", 1)
	local _, _, max = vm.countReturnsOfFunction(source)
	if max > 0 then
		obj.returns = {}
	end
	for i = 1, max do
		obj.returns[i] = export.documentObject(vm.getReturnOfFunction(source, i), has_seen) --check if bug?
	end
end ]]

--[[ export.makeDocObject["function.return"] = function(source, obj, has_seen)
	obj.desc = source.comment and getDesc(source.comment)
	obj.rawdesc = source.comment and getDesc(source.comment, true)
end ]]

--[[ export.makeDocObject["local"] = function(source, obj, has_seen)
	obj.name = source[1]
end ]]

-- export.makeDocObject["self"] = export.makeDocObject["local"]

-- export.makeDocObject["setglobal"] = export.makeDocObject["doc.class"]

--[[ export.makeDocObject["type"] = function(source, obj, has_seen)
	if export.makeDocObject["variable"](source, obj, has_seen) == false then
		return false
	end
	obj.fields = {}
	vm.getClassFields(ws.rootUri, source, vm.ANY, function(next_source, mark)
		if
			next_source.type == "doc.field"
			or next_source.type == "setfield"
			or next_source.type == "setmethod"
			or next_source.type == "tableindex"
		then
			table.insert(obj.fields, export.documentObject(next_source, has_seen))
		end
	end)
	table.sort(obj.fields, export.sortDoc)
end ]]

export.makeInferObject = setmetatable({}, {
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
	if debug then
		print(export.inspect(source))
	end
	local parent = guide.getParentFunction(source)
	return parent ~= nil and parent.type == "function"
end

export.metaObject = function(source, meta)
	meta = meta or {}

	table.insert(meta, vm.getVisibleType(source))

	if vm.isAsync(source, true) then
		table.insert(meta, "async")
	end

	if vm.getDeprecated(source) then
		table.insert(meta, "deprecated")
	end

	return meta
end

local builtins = {
	["nil"] = { kind = "builtin", value = "nil" },
	unknown = { kind = "builtin", value = "unknown" },
	any = { kind = "builtin", value = "any" },
	boolean = { kind = "builtin", value = "boolean" },
	string = { kind = "builtin", value = "string" },
	number = { kind = "builtin", value = "number" },
	integer = { kind = "builtin", value = "integer" },
	table = { kind = "builtin", value = "table" },
	["function"] = { kind = "builtin", value = "function" },
}

export.makeInferObject["nil"] = function(source)
	return util.deepCopy(builtins[source.type])
end

export.makeInferObject["any"] = function(source)
	return util.deepCopy(builtins[source.type])
end

export.makeInferObject["boolean"] = function(source)
	return util.deepCopy(builtins[source.type])
end

export.makeInferObject["string"] = function(source)
	return util.deepCopy(builtins[source.type])
end

export.makeInferObject["number"] = function(source)
	return util.deepCopy(builtins[source.type])
end

export.makeInferObject["integer"] = function(source)
	return util.deepCopy(builtins[source.type])
end

export.makeInferObject["global"] = function(source)
	if source.cate ~= "type" then
		error("ERROR: trying to extract the type from a value is not supported")
	end

	if builtins[source.name] then
		return util.deepCopy(builtins[source.name])
	else
		return {
			kind = "typereference",
			value = source.name,
		}
	end
end

-- TODO: enum type

export.makeInferObject["table"] = function(source, uri)
	local docs = source.bindDocs

	if docs then
		for _, doc in ipairs(docs) do
			if doc.type == "doc.enum" then
				--TODO: CALCULATE META? CALCULATE OPTIONAL?
				local meta = { "public" }
				local infer = {
					optional = false,
					type = {
						kind = "typereference",
						value = doc.enum[1],
					},
					view = doc.enum[1],
				}
				--
				local fields = {}
				for _, field in ipairs(vm.getFields(source)) do
					if field.type == "tablefield" then
						local kind = "property"
						local name = field.field[1]
						table.insert(fields, { kind = kind, name = name, meta = meta, infer = infer })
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
						table.insert(fields, { kind = kind, name = name, meta = meta, infer = infer })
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

	return util.deepCopy(builtins["table"])
end

export.makeInferObject["function"] = function(source, uri)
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
			return view == "table" and util.deepCopy(builtins["table"]) or nil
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
			return (view == "table" and not ret.comment) and util.deepCopy(builtins["table"]) or nil
		end)

		table.insert(returns, { name = name, documentation = documentation, infer = retType })
	end

	local overloads = {}
	local docs = source.bindDocs

	if docs then
		for _, doc in ipairs(docs) do
			if doc.type == "doc.overload" then
				local overload = export.makeInferObject[doc.overload.type](doc.overload, uri)
				table.insert(overloads, overload)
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

export.makeInferObject["doc.type"] = function(source, uri)
	local types = {}
	for _, type_ in ipairs(source.types) do
		types[#types + 1] = export.makeInferObject[type_.type](type_, uri)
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

export.makeInferObject["doc.type.name"] = function(source, uri)
	--[[ local generics = {}

	for i, sign in ipairs(source.signs or {}) do
		generics[i] = export.makeInferObject(sign, uri)
	end ]]

	local value = source[1]

	if builtins[value] then
		return util.deepCopy(builtins[value])
	else
		return {
			kind = "typereference",
			value = value,
		}
	end
end

export.makeInferObject["generic"] = function(source, uri)
	local inferObject = export.inferObject({ source.proto })
	return inferObject.type
end

export.makeInferObject["doc.generic.name"] = function(source, uri)
	return {
		kind = "genericreference",
		value = source[1],
	}
end

export.makeInferObject["doc.type.array"] = function(source, uri)
	local items = export.inferObject({ source.node })
	return {
		kind = "array",
		items = items.type,
	}
end

export.makeInferObject["doc.type.sign"] = function(source, uri)
	local base = export.makeInferObject[source.node.type](source.node)

	local arguments = {}
	for i, sign in ipairs(source.signs or {}) do
		arguments[i] = export.makeInferObject[sign.type](sign, uri)
	end

	return {
		kind = "typegenericreference",
		base = base,
		arguments = arguments,
	}

	--[[ local buf = {}
	for i, sign in ipairs(source.signs) do
		local view = vm.getInfer(sign):view(uri)
		-- Strip outer <> from generic names since the sign
		-- already wraps parameters in <>, avoiding list<<T>>
		if view and view:sub(1, 1) == "<" and view:sub(-1) == ">" then
			view = view:sub(2, -2)
		end
		buf[i] = view
	end

	local node = vm.compileNode(source)
	for c in node:eachObject() do
		if guide.isLiteral(c) then
			---@cast c parser.object
			local view = vm.getInfer(c):view(uri)
			if view then
				-- infer._drop[view] = true
			end
		end
	end
	return ("%s<%s>"):format(source.node[1], table.concat(buf, ", ")) ]]
end

export.makeInferObject["doc.type.table"] = function(source, uri)
	local fields = {}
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

		--[[ local name = source.isTuple and ("[%d]"):format(i)
			or field.name.type == "doc.type" and ("[%s]"):format(vm.getInfer(field.name):view(uri))
			or type(field.name[1] == "string") and field.name[1]
			or ("[%q]"):format(field.name[1]) ]]
		local documentation = ""
		local fieldType = export.inferObject({ field })
		-- local optional = fieldInfer and fieldInfer.node:isOptional() or false

		table.insert(
			fields,
			-- { kind = kind, name = name, documentation = documentation, infer = fieldType, optional = optional }
			{ kind = kind, name = name, documentation = documentation, infer = fieldType }
		)

		::continue::
	end

	return {
		kind = "table",
		fields = fields,
	}
	--[[ local buf = {}
		buf[#buf + 1] = source.isTuple and "[" or "{ "
		for i, field in ipairs(source.fields) do
			if i > 1 then
				buf[#buf + 1] = ", "
			end
			if not source.isTuple then
				local key = field.name
				if key.type == "doc.type" then
					buf[#buf + 1] = ("[%s]: "):format(vm.getInfer(key):view(uri))
				elseif type(key[1]) == "string" then
					buf[#buf + 1] = key[1] .. ": "
				else
					buf[#buf + 1] = ("[%q]: "):format(key[1])
				end
			end
			buf[#buf + 1] = vm.getInfer(field.extends):view(uri)
		end
		buf[#buf + 1] = source.isTuple and "]" or " }"
		return table.concat(buf) ]]
end

export.makeInferObject["doc.type.string"] = function(source, uri)
	return {
		kind = "stringliteral",
		value = util.viewString(source[1], source[2]),
	}
end

export.makeInferObject["doc.type.boolean"] = function(source, uri)
	return {
		kind = "booleanliteral",
		value = ("%q"):format(source[1]),
	}
end

export.makeInferObject["doc.type.integer"] = function(source, uri)
	return {
		kind = "numericliteral",
		value = ("%q"):format(source[1]),
	}
end

export.makeInferObject["doc.type.code"] = function(source, uri)
	print("MakeInferObject['doc.type.code'] error: unsupported")
	-- return ("`%s`"):format(source[1])
end

export.makeInferObject["doc.type.function"] = function(source, uri)
	local generics = {}

	--Forcing sign calculation
	local sign = vm.getSign(source)

	--TODO: does this work?
	--This was copied as is from :case("function")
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
			return view == "table" and util.deepCopy(builtins["table"]) or nil
		end) ]]
		local argType = export.inferObject({ arg })

		table.insert(arguments, { name = name, infer = argType })
	end

	local returns = {}

	for _, ret in ipairs(source.returns) do
		local name = ret.name and ret.name[1] or ""
		--[[ local retType = export.inferObject({ ret }, function(_, _, view)
			return view == "table" and util.deepCopy(builtins["table"]) or nil
		end) ]]
		local retType = export.inferObject({ ret })

		table.insert(returns, { name = name, infer = retType })
	end

	return {
		kind = "function",
		generics = generics,
		arguments = arguments,
		returns = returns,
	}
end

export.makeInferObject["doc.field.name"] = function(source, uri)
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
		local optional = infer.node:isOptional()

		-- print(i)
		-- print("source", export.inspect(source))
		-- print("source view", view)

		if view == "any" then
			return { view = view, type = util.deepCopy(builtins["any"]), optional = optional }, infer, source
		end

		--[[ if debug then
		print("view", export.inspect(infer.views))
		print("subviews", export.inspect(infer:getSubViews()))
	end ]]

		local typeNodes = {}

		for typeNode in infer.node:eachObject() do
			--[[ local typeNodeView = vm.getInfer(typeNode):view()
			typeNodes[typeNodeView] = typeNode ]]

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

		-- print("source subviews", export.inspect(subViews))

		for _, subView in ipairs(subViews) do
			local resolvedType = resolveType(source, typeNodes[subView], subView)

			if resolvedType then
				table.insert(types, resolvedType)
				goto continue
			end

			if subView == "table" then
				local fields = export.fieldsObject(source)

				if #fields == 0 then
					table.insert(types, util.deepCopy(builtins["table"]))
					goto continue
				end

				table.insert(types, { kind = "table", fields = fields })
			else
				local typeNode = typeNodes[subView]
				local nodeType = typeNode and export.makeInferObject[typeNode.type](typeNode, wsRootUri) or nil

				if not nodeType then
					goto continue
				end

				table.insert(types, nodeType)
			end

			::continue::
		end

		-- print("types", #types)

		if #types == 1 then
			if types[1].type then
				-- print(export.inspect(types[1]))
				print(export.inspect(types[1]))
			end
			return { view = view, type = types[1], optional = optional }, infer, source
		elseif #types > 1 then
			return { view = view, type = { kind = "union", types = types }, optional = optional }, infer, source
		end
	end

	return { view = "unknown", type = util.deepCopy(builtins["unknown"]), optional = false }, nil, nil
end

--[[ export.makeDocObject["doc.type"] = function(source, init, has_seen)
	local doc = init
	print(export.inspect(init))

	doc.infer = export.documentObjectType(source)

	return init
end ]]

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
					duplicate.location.file,
					duplicate.location.start[1],
					duplicate.location.start[2]
				)
			)
		end

		table.insert(fields, fieldDocs[1])

		::continue::
	end

	--[[ for _, child in pairs(fieldSourceGroups) do
		for _, field in ipairs(child) do
			table.insert(fields, field.doc)
		end
	end ]]

	--[[ for key, value in pairs(children) do
		if #value > 1 then
			print("duplicates", key)
			for index, duplicate in ipairs(value) do
				print(
					index,
					string.format(
						"%s:%d:%d",
						duplicate.location.file,
						duplicate.location.start[1],
						duplicate.location.start[2]
					)
				)
			end
		end
	end ]]

	table.sort(fields, export.sortDoc)

	return fields
end

function export.documentObject(source)
	local obj = export.makeDocObject["INIT"](source)

	--[[ print(
		obj.type,
		obj.name,
		obj.location.file,
		export.inspect(obj.location.start),
		export.inspect(obj.location.finish)
	) ]]

	-- export.objTypes[obj.type] = export.objTypes[obj.type] and export.objTypes[obj.type] + 1 or 1

	local res = export.makeDocObject[obj.type](source, obj)

	return res and res or nil
end

-- export.objTypes = {}

export.makeDocObject = setmetatable({}, {
	__index = function(t, k)
		return function()
			print('MakeDocObject error: no type "' .. k .. '"')
		end
	end,
})

export.makeDocObject["INIT"] = function(source)
	local ok, desc = pcall(getDesc, source)

	return {
		category = source.cate,
		type = source.type,
		documentation = ok and desc or "",
		location = {
			file = export.getLocalPath(guide.getUri(source)),
			start = source.start and { guide.rowColOf(source.start) },
			finish = source.finish and { guide.rowColOf(source.finish) },
		},
	}
end

export.makeDocObject["variable"] = function(source, init)
	local definitions = vm.getDefs(source)

	assert(
		#definitions == 1,
		string.format("Global '%s' with an unexpected number of definitions received", source.name)
	)

	local definition = definitions[1]

	return util.tableMerge({ category = init.category }, export.documentObject(definition))
end

export.makeDocObject["type"] = function(source, init)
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
				init.location.file,
				init.location.start and init.location.start[1] or -1,
				init.location.start and init.location.start[2] or -1
			)
		)
		print("The symbol will be skipped.")
		return nil
	elseif #definitions > 1 then
		print(string.format("MakeDocObject['type'] warning: received source with %s definitions.", #definitions))
		for index, definition in ipairs(definitions) do
			local duplicate = export.makeDocObject["INIT"](definition)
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

	if definition.type == "doc.class" then
		-- print("doc.class", definition.class[1])
		local doc = export.documentObject(definition)

		if doc then
			return util.tableMerge({ category = init.category }, doc)
		end
	elseif definition.type == "doc.alias" then
		local doc = export.documentObject(definition)

		if doc then
			return util.tableMerge({ category = init.category }, doc)
		end
	elseif definition.type == "doc.enum" then
		local doc = export.documentObject(definition)

		if doc then
			return util.tableMerge({ category = init.category }, doc)
		end
	elseif definition.type == "tablefield" then
		--TODO: FILTER OUT IN gatherGlobals
	else
		print("unexpecteeeed", definition.type)
	end

	return nil
end

-- TODO: global types
export.makeDocObject["global"] = function(source, init)
	return export.makeDocObject[source.cate](source, init)
end

export.makeDocObject["setfield"] = function(source, init)
	assert(source.field ~= nil, "Setfield source without field property")
	assert(source.value ~= nil, "Setfield source without value property")

	-- local extends = source.extends or source.value --doc.class or other
	-- init.file = export.getLocalPath(guide.getUri(source))
	-- init.extends = extends and export.documentObject(extends)

	local doc = init

	local field = source.field
	local value = source.value

	if field[1] == "__index" then
		print(
			string.format(
				"MakeDocObject['setfield'] warning: skipping '__index' metamethod, found at '%s:%d:%d'",
				init.location.file,
				init.location.start[1],
				init.location.start[2]
			)
		)
		return nil
	end

	-- debug = field[1] == "F"

	if debug then
		-- print(export.inspect(source))
	end

	doc.kind = "property"
	doc.name = field[1]
	doc.meta = export.metaObject(source)
	doc.infer = export.inferObject({ field, value })

	-- debug = false

	return doc
end

export.makeDocObject["getfield"] = function(source, init)
	-- print(export.inspect(source))
	print(
		string.format(
			"MakeDocObject['getfield'] warning: skipping '%s', found at %s:%d:%d",
			source._variableNode.id,
			init.location.file,
			init.location.start[1],
			init.location.start[2]
		)
	)
end

export.makeDocObject["setmethod"] = function(source, init)
	assert(source.method ~= nil, "ERROR: Setmethod source without method property")

	local doc = init
	local method = source.method

	doc.kind = "property"
	doc.name = method[1]
	doc.meta = export.metaObject(source, { "method" })
	doc.infer = export.inferObject({ method })

	return doc
end

export.makeDocObject["setindex"] = function(source, init)
	local doc = init
	local index = source.index
	local value = source.value

	--TODO: tables could be indexed with other tables as well
	if index.type == "string" then
		doc.kind = "property"
	else
		doc.kind = "index"
	end
	doc.name = index[1]
	doc.meta = export.metaObject(source)
	doc.infer = export.inferObject({ value })

	return doc
end

export.makeDocObject["tablefield"] = function(source, init)
	local doc = init

	assert(source.field ~= nil, "Tablefield source without field property")
	assert(source.value ~= nil, "Tablefield source without value property")

	local field = source.field
	local value = source.value

	doc.kind = "property"
	doc.name = field[1]
	doc.meta = export.metaObject(source)
	doc.infer = export.inferObject({ field, value })

	return doc
end

export.makeDocObject["tableindex"] = function(source, init)
	local doc = init
	local index = source.index
	local value = source.value

	--TODO: tables could be indexed with other tables as well
	if index.type == "string" then
		doc.kind = "property"
	else
		doc.kind = "index"
	end
	doc.name = index[1]
	doc.meta = export.metaObject(source)
	doc.infer = export.inferObject({ index, value })

	return doc
end

--TODO: extends (parents)
export.makeDocObject["doc.class"] = function(source, init)
	local doc = init
	local class = source.class

	doc.kind = "class"
	doc.name = class[1]
	doc.meta = export.metaObject(source)
	doc.infer = {
		optional = false,
		view = class[1],
		type = {
			kind = "table",
			fields = export.fieldsObject(source),
		},
	}

	--[[ local extends = source.extends or source.value --doc.class or other
	local field = source.field or source.method
	obj.name = type(field) == "table" and field[1] or nil
	obj.file = export.getLocalPath(guide.getUri(source))
	obj.extends = extends and export.documentObject(extends, has_seen)
	obj.async = vm.isAsync(source, true) and true or false
	obj.deprecated = vm.getDeprecated(source) and true or false
	obj.visible = vm.getVisibleType(source) ]]

	return doc
end

export.makeDocObject["doc.field"] = function(source, init)
	assert(source.field ~= nil, "ERROR: doc.field source missing field")
	assert(source.extends ~= nil, "ERROR: doc.field source missing extends")

	local doc = init

	local field = source.field
	local extends = source.extends

	if field.type == "doc.field.name" then
		doc.kind = "property"
		doc.name = field[1]
	else
		doc.kind = "index"
		doc.name = ("%s"):format(vm.getInfer(field):view(ws.rootUri))
	end
	doc.meta = export.metaObject(source)
	doc.infer = export.inferObject({ extends })

	--[[ doc.file = export.getLocalPath(guide.getUri(source))
	doc.extends = source.extends and export.documentObject(source.extends, has_seen) --check if bug?
	doc.async = vm.isAsync(source, true) and true or false --if vm.isAsync(set, true) then result.defines[#result.defines].extends['async'] = true end
	doc.deprecated = vm.getDeprecated(source) and true or false --  if (depr and not depr.versions) the result.defines[#result.defines].extends['deprecated'] = true end
	doc.visible = vm.getVisibleType(source) ]]

	return doc
end

--TODO: GENERIC constraints
export.makeDocObject["doc.alias"] = function(source, init)
	local doc = init
	local alias = source.alias
	local extends = source.extends
	local signs = source.signs or {}

	local generics = {}
	for _, sign in ipairs(signs) do
		table.insert(generics, { name = sign[1], constraints = {} })
	end

	doc.kind = "alias"
	doc.name = alias[1]
	doc.meta = export.metaObject(source)
	doc.infer = export.inferObject({ extends })
	doc.generics = generics

	return doc
end

export.makeDocObject["doc.enum"] = function(source, init)
	local doc = init
	local enum = source.enum
	local bindSource = source.bindSource

	--Luals doesn't allow for any type of additional annotations to occour between @enum and the table it refers to
	--If such case happens, luals is not able to retrieve the enums source and bindSource won't be found
	--That currently happens only with an unused enum vim.lsp.protocol.Methods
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
				init.location.file,
				init.location.start[1],
				init.location.start[2]
			)
		)

		doc.kind = "alias"
		doc.name = enum[1]
		doc.meta = export.metaObject(source)
		doc.infer = {
			view = "any",
			type = util.deepCopy(builtins["any"]),
			optional = false,
		}
		doc.generics = {}

		return doc
	end

	local fields = {}
	for _, field in ipairs(bindSource or {}) do
		local fieldType = export.makeInferObject[field.value.type](field.value)
		local fieldValue = type(field.value) == "string" and field.value or string.format("%s", field.value[1])

		if field.type == "tablefield" then
			local kind = "property"
			local name = type(field.field[1]) == "string" and field.field[1] or string.format("%d", field.field[1])

			table.insert(fields, { kind = kind, name = name, type = fieldType, value = fieldValue })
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

			table.insert(fields, { kind = kind, name = name, type = fieldType, value = fieldValue })
			goto continue
		end

		error(string.format("MakeDocObject['doc.enum'] error: field unsupported field type in enum '%s'", enum[1]))

		::continue::
	end

	doc.kind = "enum"
	doc.name = enum[1]
	doc.meta = export.metaObject(source)
	doc.fields = fields

	return doc
end

---gathers the globals that are to be exported in documentation
---@async
---@return table globals
function export.gatherGlobals()
	-- Adding a new line after "Loading documents ..." in cli output
	print("")

	local globals = { vm.getGlobal("variable", "vim") }
	local typeGlobals = vm.getGlobals("type")

	-- table.insert(globals, vm.getGlobals("type")[1])
	--[[ for i = 1, 3, 1 do
		table.insert(globals, typeGlobals[i])
	end ]]
	for _, typeGlobal in ipairs(typeGlobals) do
		table.insert(globals, typeGlobal)
	end

	return globals
end

---builds a lua table of based on `globals` and their elements
---@async
---@param globals table
---@param callback fun(i, max)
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

---takes the table from `makeDocs`, serializes it, and exports it
export.serializeAndExport = function(docs, outputDir)
	local old_jsonb_supportSparseArray = jsonb.supportSparseArray
	jsonb.supportSparseArray = true

	local exportPath = outputDir
	local variablesPath = outputDir
	local typesPath = outputDir .. "/type"

	--export all docs  to json

	local jsonPath = exportPath .. "/doc.json"
	local ok, err = util.saveFile(jsonPath, jsonb.beautify(docs))

	if not ok then
		return false, { jsonPath }, { err }
	end

	--export variable docs to json

	-- local variableDocs = {}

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

	local variableJsons = {}
	for i = 1, #docs do
		local doc = docs[i]
		if doc.category == "variable" then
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
	end

	--export type docs to json

	--TODO: CREATE TYPE DIR IF NOT EXISTS
	local typeDocs = {}

	for i = 1, #docs do
		local doc = docs[i]
		if doc.category == "type" then
			table.insert(typeDocs, doc)
		end
	end

	for i = 1, #typeDocs do
		local typeDoc = typeDocs[i]
		local typePath = typesPath .. "/" .. typeDoc.name .. ".json"

		local typeOk, typeErr = util.saveFile(typePath, jsonb.beautify(typeDoc))

		if not typeOk then
			return false, { typePath }, { typeErr }
		end
	end

	--[[ for i = 1, #variableDocs do
		local variableDoc = variableDocs[i]
		local variablePath = variablesPath .. "/" .. variableDoc.name .. ".json"

		local variableOk, variableErr = util.saveFile(variablePath, jsonb.beautify(variableDoc))

		if not variableOk then
			return false, { variablePath }, { variableErr }
		end
	end ]]

	jsonb.supportSparseArray = old_jsonb_supportSparseArray

	return true, { jsonPath }
end

-- fitbit air screensless personalized obsidian 84

return export
