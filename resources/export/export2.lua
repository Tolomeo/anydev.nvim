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
	if a.name and b.name and a.name ~= b.name then
		return a.name < b.name
	end

	if a.location.file ~= b.location.file then
		return a.location.file < b.location.file
	end

	return export.positionOf(a.location.start) < export.positionOf(b.location.start)
end

--[[ export.makeDocObject["doc.alias"] = function(source, obj, has_seen)
	obj.file = export.getLocalPath(guide.getUri(source))
end ]]

--[[ export.makeDocObject["doc.enum"] = function(source, obj, has_seen)
	obj.file = export.getLocalPath(guide.getUri(source))
end ]]

--[[ export.makeDocObject["doc.class"] = function(source, obj, has_seen)
	local extends = source.extends or source.value --doc.class or other
	local field = source.field or source.method
	obj.name = type(field) == "table" and field[1] or nil
	obj.file = export.getLocalPath(guide.getUri(source))
	obj.extends = extends and export.documentObject(extends, has_seen)
	obj.async = vm.isAsync(source, true) and true or false
	obj.deprecated = vm.getDeprecated(source) and true or false
	obj.visible = vm.getVisibleType(source)
end ]]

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

local vm = require("vm")
local guide = require("parser.guide")

local function isInMeta(source)
	local uri = guide.getUri(source)
	if not uri or uri == "" then
		return false
	end

	local path = fs.canonical(furi.decode(uri)):string()
	local meta = fs.canonical(METAPATH):string()
	local relative = fs.relative(path, meta):string()

	return relative ~= ".." and relative:sub(1, 3) ~= "../" and relative:sub(1, 3) ~= "..\\"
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

export.makeInferObject = setmetatable({}, {
	__index = function(_, k)
		return function()
			print('MakeInferObject error: no type "' .. k .. '"')
		end
	end,
})

export.makeInferObject["builtin"] = function(source)
	if not builtins[source.type] then
		error(string.format("MakeInferObject['builtin'] error: '%s' is not a builtin", source.type))
	end

	return util.deepCopy(builtins[source.type])
end

export.makeInferObject["nil"] = export.makeInferObject["builtin"]

export.makeInferObject["any"] = export.makeInferObject["builtin"]

export.makeInferObject["boolean"] = export.makeInferObject["builtin"]

export.makeInferObject["string"] = export.makeInferObject["builtin"]

export.makeInferObject["number"] = export.makeInferObject["builtin"]

export.makeInferObject["integer"] = export.makeInferObject["builtin"]

export.makeInferObject["global"] = function(source)
	if source.cate ~= "type" then
		error("ERROR: trying to extract the type from a value is not supported")
	end

	--[[ if source.name == "vim.treesitter.highlighter" then
			print(export.inspect(source))
		end ]]

	if builtins[source.name] then
		return util.deepCopy(builtins[source.name])
	else
		return {
			kind = "typereference",
			value = source.name,
		}
	end
end

export.makeInferObject["table"] = function(source, uri)
	local docs = source.bindDocs

	if docs then
		for _, doc in ipairs(docs) do
			if doc.type == "doc.enum" then
				-- TODO: handle enums
				-- return "enum " .. doc.enum[1]
				return {
					kind = "enum",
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
	--[[ return {
		kind = "table",
	} ]]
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

		local argType, argInfer = export.inferObject({ arg }, function(_, _, view)
			return view == "table" and util.deepCopy(builtins["table"]) or nil
		end)
		local optional = argInfer and argInfer.node:isOptional() or false

		table.insert(arguments, { name = name, documentation = documentation, infer = argType, optional = optional })
	end

	local returns = {}
	local _, _, returnsCount = vm.countReturnsOfFunction(source)

	for i = 1, returnsCount do
		local ret = vm.getReturnOfFunction(source, i)

		assert(ret ~= nil, "ERROR: could not infer return type")

		local name = ret.name or ""
		local documentation = ret.comment and getDesc(ret.comment) or ""
		local retType, retInfer = export.inferObject({ ret }, function(_, _, view)
			return (view == "table" and not ret.comment) and util.deepCopy(builtins["table"]) or nil
		end)
		local optional = retInfer and retInfer.node:isOptional() or false

		table.insert(returns, { name = name, documentation = documentation, infer = retType, optional = optional })
	end

	return {
		kind = "function",
		generics = generics,
		arguments = arguments,
		returns = returns,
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

	-- print(export.inspect(export.makeInferObject[source[1]](source, uri)))

	local value = source[1]

	if builtins[value] then
		return util.deepCopy(builtins[value])
	else
		return {
			kind = "typereference",
			value = value,
		}
	end

	--[[ return {
		kind = "typereference",
		-- generics = generics,
		value = source[1],
	} ]]
end

export.makeInferObject["generic"] = function(source, uri)
	local inferObject = export.inferObject({ source.proto })
	return inferObject
end

export.makeInferObject["doc.generic.name"] = function(source, uri)
	return {
		kind = "genericreference",
		value = source[1],
	}
end

export.makeInferObject["doc.type.array"] = function(source, uri)
	local itemsInfer = export.inferObject({ source.node })
	return {
		kind = "array",
		items = itemsInfer,
	}
end

--TODO: return { type: "generictypereference", type = type, parameters = parameters }
export.makeInferObject["doc.type.sign"] = function(source, uri)
	-- print(source.node.type, export.inspect())
	local baseType = export.makeInferObject[source.node.type](source.node)

	local parameters = {}
	for i, sign in ipairs(source.signs or {}) do
		parameters[i] = export.makeInferObject[sign.type](sign, uri)
	end

	baseType.parameters = parameters

	return baseType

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
	--[[ if #source.fields == 0 then
			infer._hasTable = true
			return
		end ]]
	-- infer._hasClass = true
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
		local fieldType, fieldInfer = export.inferObject({ field })
		local optional = fieldInfer and fieldInfer.node:isOptional() or false

		table.insert(
			fields,
			{ kind = kind, name = name, documentation = documentation, infer = fieldType, optional = optional }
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
		local argType, argInfer = export.inferObject({ arg })
		local optional = argInfer and argInfer.node:isOptional() or false

		table.insert(arguments, { name = name, infer = argType, optional = optional })
	end

	local returns = {}

	for _, ret in ipairs(source.returns) do
		local name = ret.name and ret.name[1] or ""
		--[[ local retType, retInfer = export.inferObject({ ret }, function(_, _, view)
			return view == "table" and util.deepCopy(builtins["table"]) or nil
		end) ]]
		local retType, retInfer = export.inferObject({ ret })
		local optional = retInfer and retInfer.node:isOptional() or false

		table.insert(returns, { name = name, infer = retType, optional = optional })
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

--TODO: Finish implementing infer:view logics
function export.inferObject(sources, resolveType)
	resolveType = resolveType or function()
		return nil
	end

	local wsRootUri = ws.rootUri

	for _, source in ipairs(sources) do
		local infer = vm.getInfer(source)
		local view = infer:view(wsRootUri)

		-- print(i)
		-- print("source", export.inspect(source))
		-- print("source view", view)

		--TODO: if view == "any"
		if infer.views["any"] then
			return { view = view, type = util.deepCopy(builtins["any"]) }, infer, source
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
				local children = vm.getFields(source)

				if not children then
					table.insert(types, util.deepCopy(builtins["table"]))
					goto continue
				end

				for i = #children, 1, -1 do
					if isInMeta(children[i]) then
						table.remove(children, i)
					end
				end

				--TODO: REMOVE?
				if #children == 0 then
					table.insert(types, util.deepCopy(builtins["table"]))
					goto continue
				end

				local fields = {}
				for _, field in ipairs(children) do
					local fieldDoc = export.documentObject(field)
					table.insert(fields, fieldDoc)
				end

				if #fields == 0 then
					table.insert(types, util.deepCopy(builtins["table"]))
					goto continue
				end

				table.sort(fields, export.sortDoc)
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
			return { view = view, type = types[1] }, infer, source
		elseif #types > 1 then
			return { view = view, type = { kind = "union", types = types } }, infer, source
		end
	end

	return { view = "unknown", type = util.deepCopy(builtins["unknown"]) }, nil, nil
end

function export.followTypes(inferSource, inferObject, documentObjectField)
	documentObjectField = documentObjectField or export.documentObject

	local inferObjectTypes = inferObject.type.kind == "union" and inferObject.type.types or { inferObject.type }

	--[[ for _, inferObjectType in ipairs(inferObjectTypes) do
		if
			(inferObjectType.kind == "table" and not inferObjectType.fields)
			or (inferObjectType.kind == "builtin" and inferObjectType.value == "table")
		then
			local fields = export.documentObjectFields(inferSource, documentObjectField)

			if #fields > 0 then
				inferObjectType.kind = "table"
				inferObjectType.value = nil
				inferObjectType.fields = fields
			else
				inferObjectType.kind = "builtin"
				inferObjectType.value = "table"
			end
		end
	end ]]

	return inferObject
end

--TODO: merge fields with the same name (look at vim.v)
--TODO: optional fields
function export.documentObjectFields(source, documentObjectField)
	local sources = {}
	local has_seen = {}

	local function addFields(fields)
		for _, fieldObj in ipairs(fields or {}) do
			if not has_seen[fieldObj] then
				has_seen[fieldObj] = true
				sources[#sources + 1] = fieldObj
			end
		end
	end

	addFields(vm.getFields(source))

	local docs = {}

	for _, fieldObj in ipairs(sources) do
		-- if not isSourceBuiltin(fieldObj) then
		local fieldDoc = documentObjectField(fieldObj)

		if fieldDoc then
			docs[#docs + 1] = fieldDoc
		end
		-- end
	end

	table.sort(docs, export.sortDoc)

	return docs
end

--[[ export.makeDocObject["doc.type"] = function(source, init, has_seen)
	local doc = init
	print(export.inspect(init))

	doc.infer = export.documentObjectType(source)

	return init
end ]]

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
	-- local definitions = source:getSets(ws.rootUri)
	local definitions = vm.getDefs(source)

	assert(
		#definitions == 1,
		string.format("Global '%s' with an unexpected number of definitions received", source.name)
	)

	return util.tableMerge({ category = init.category }, export.documentObject(definitions[1]))
end

-- TODO: global types
export.makeDocObject["global"] = function(source, init)
	assert(source.cate == "variable", "ERROR: global types yet to be implemented")

	return export.makeDocObject[source.cate](source, init)

	--[[ for _, set in ipairs(definitions) do
		if
			set.type == "setglobal"
			or set.type == "setfield"
			or set.type == "setmethod"
			or set.type == "setindex"
			or set.type == "doc.alias"
			or set.type == "doc.enum"
			or set.type == "doc.class"
		then
			table.insert(obj.defines, export.documentObject(set, has_seen))
		end
	end
	if #obj.defines == 0 then
		return false
	end
	table.sort(obj.defines, export.sortDoc) ]]
end

export.documentObjectMeta = function(source, meta)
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
	doc.meta = export.documentObjectMeta(source)

	local inferObject, _, inferSource = export.inferObject({ field, value })
	doc.infer = inferSource and export.followTypes(inferSource, inferObject) or inferObject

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
	doc.meta = export.documentObjectMeta(source, { "method" })

	local inferObject = export.inferObject({ method })
	doc.infer = export.followTypes(method, inferObject)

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
	doc.meta = export.documentObjectMeta(source)

	local inferObject = export.inferObject({ value })
	doc.infer = export.followTypes(value, inferObject)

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
	doc.meta = export.documentObjectMeta(source)

	local inferObject, _, inferSource = export.inferObject({ field, value })
	doc.infer = inferSource and export.followTypes(inferSource, inferObject) or inferObject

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
	doc.meta = export.documentObjectMeta(source)

	local inferObject, _, inferSource = export.inferObject({ index, value })
	doc.infer = inferSource and export.followTypes(inferSource, inferObject) or inferObject

	return doc
end

export.makeDocObject["doc.field"] = function(source, init)
	assert(source.field ~= nil, "ERROR: doc.field source missing field")
	assert(source.extends ~= nil, "ERROR: doc.field source missing extends")

	local doc = init

	doc.meta = export.documentObjectMeta(source)

	local field = source.field
	local extends = source.extends

	if field.type == "doc.field.name" then
		doc.kind = "property"
		doc.name = field[1]
	else
		doc.kind = "index"
		doc.name = ("%s"):format(vm.getInfer(field):view(ws.rootUri))
	end

	-- TODO: follow?
	local inferObject = export.inferObject({ extends })
	doc.infer = export.followTypes(extends, inferObject)

	--[[ doc.file = export.getLocalPath(guide.getUri(source))
	doc.extends = source.extends and export.documentObject(source.extends, has_seen) --check if bug?
	doc.async = vm.isAsync(source, true) and true or false --if vm.isAsync(set, true) then result.defines[#result.defines].extends['async'] = true end
	doc.deprecated = vm.getDeprecated(source) and true or false --  if (depr and not depr.versions) the result.defines[#result.defines].extends['deprecated'] = true end
	doc.visible = vm.getVisibleType(source) ]]

	return doc
end

---gathers the globals that are to be exported in documentation
---@async
---@return table globals
function export.gatherGlobals()
	-- Adding a new line after "Loading documents ..." in cli output
	print("")

	local globals = util.valuesOf(vm.getExportableGlobals())
	local exportedGlobals = {}

	for _, source in ipairs(globals) do
		-- TODO: env var
		if source.name == "vim" then
			table.insert(exportedGlobals, source)
		end
	end

	return exportedGlobals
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

	--export type docs to json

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

return export
