-- Workspace-wide problems in fzf-lua, for Python, Rust and C/C++.
--
-- LSP/ALE diagnostics only cover buffers you have open, so this runs the
-- project's checkers over the whole repo and streams the results into fzf as
-- each one finishes. Which checkers run is decided from the repo itself:
--
--   Python  (pyproject.toml / setup.py / setup.cfg / pyrightconfig.json, or a python buffer)
--     ruff     always   syntax errors / undefined names count as errors, the rest are warnings
--     pyright  always   honours [tool.pyright] / pyrightconfig.json
--     mypy     opts.mypy (whole-project mypy often stops at "Duplicate module named ...")
--   Rust    (Cargo.toml)
--     cargo clippy (or cargo check if clippy isn't installed) over the whole workspace
--   C/C++   (compile_commands.json, or Makefiles)
--     every translation unit is re-compiled with its own compiler and flags into
--     /dev/null, so you get exactly what the real build would say (incl. headers and
--     warnings like -Wreturn-type that -fsyntax-only never reaches), and nothing is written.
--     With no compile_commands.json, the commands come from `make -n -B` on each
--     Makefile (a dry run: nothing is built or written).
--
-- Entries look like `path:line:col: E source message`, so fzf-lua's normal file
-- actions apply: <cr> opens at the spot, alt-q sends the selection to quickfix,
-- and the builtin previewer highlights the line.

local M = {}

local PY_MARKERS = { "pyproject.toml", "setup.py", "setup.cfg", "pyrightconfig.json" }
local SCAN_DEPTH = 4 -- how deep to look for Makefiles / compile_commands.json
local SKIP_DIRS = {
	[".git"] = true, ["node_modules"] = true, ["venv"] = true, [".venv"] = true,
	["target"] = true, ["__pycache__"] = true, [".cache"] = true,
}

---------------------------------------------------------------------------
-- helpers
---------------------------------------------------------------------------

-- prefer PATH, fall back to Mason's bin dir (it's only on PATH once mason has loaded)
local function find_bin(name)
	local bin = vim.fn.exepath(name)
	if bin ~= "" then
		return bin
	end
	local mason = vim.fs.joinpath(vim.fn.stdpath("data"), "mason", "bin", name)
	return vim.uv.fs_stat(mason) and mason or nil
end

local function find_python(root)
	for _, venv in ipairs({ "venv", ".venv", "env" }) do
		local py = vim.fs.joinpath(root, venv, "bin", "python")
		if vim.uv.fs_stat(py) then
			return py
		end
	end
	if vim.env.VIRTUAL_ENV then
		return vim.fs.joinpath(vim.env.VIRTUAL_ENV, "bin", "python")
	end
	return vim.fn.exepath("python3")
end

local function abspath(dir, file)
	if not file:match("^/") then
		file = vim.fs.joinpath(dir, file)
	end
	return vim.fs.normalize(vim.fs.abspath(file))
end

local function one_line(msg)
	return (msg:gsub("\194\160", " "):gsub("%s*\n%s*", " ⏎ "))
end

local function err_text(out, fallback)
	local s = vim.trim(out.stderr or "")
	if s == "" then
		s = vim.trim(out.stdout or "")
	end
	if s == "" then
		return fallback
	end
	local lines = vim.split(s, "\n")
	return table.concat(vim.list_slice(lines, math.max(1, #lines - 4)), "\n")
end

-- split a shell command line into words (handles '...', "...", \x and quotes
-- in the middle of a word like -MF"out/x.d"); good enough for make output
local function shell_split(line)
	local words, cur, i, quote, have = {}, {}, 1, nil, false
	while i <= #line do
		local c = line:sub(i, i)
		if quote then
			if c == quote then
				quote = nil
			elseif c == "\\" and quote == '"' and i < #line then
				i = i + 1
				cur[#cur + 1] = line:sub(i, i)
			else
				cur[#cur + 1] = c
			end
		elseif c == "'" or c == '"' then
			quote, have = c, true
		elseif c == "\\" and i < #line then
			i = i + 1
			cur[#cur + 1], have = line:sub(i, i), true
		elseif c:match("%s") then
			if have then
				words[#words + 1], cur, have = table.concat(cur), {}, false
			end
		else
			cur[#cur + 1], have = c, true
		end
		i = i + 1
	end
	if have then
		words[#words + 1] = table.concat(cur)
	end
	return words
end

-- breadth-limited scan of the repo for files matching `pred(name)`
local function scan(root, pred)
	local found = {}
	for name, type in vim.fs.dir(root, {
		depth = SCAN_DEPTH,
		skip = function(dir)
			return not SKIP_DIRS[vim.fs.basename(dir)]
		end,
	}) do
		if type == "file" and pred(vim.fs.basename(name)) then
			found[#found + 1] = vim.fs.joinpath(root, name)
		end
	end
	table.sort(found)
	return found
end

-- run jobs with at most `limit` in flight; on_each(job, out), then on_all()
local function run_pool(jobs, limit, on_each, on_all)
	local next_i, running = 1, 0
	local function pump()
		while running < limit and next_i <= #jobs do
			local job = jobs[next_i]
			next_i, running = next_i + 1, running + 1
			local ok, err = pcall(vim.system, job.cmd, { cwd = job.cwd, text = true }, function(out)
				vim.schedule(function()
					running = running - 1
					on_each(job, out)
					pump()
				end)
			end)
			if not ok then
				running = running - 1
				on_each(job, { code = -1, stdout = "", stderr = tostring(err) })
			end
		end
		if running == 0 and next_i > #jobs then
			on_all()
		end
	end
	if #jobs == 0 then
		on_all()
	else
		pump()
	end
end

---------------------------------------------------------------------------
-- checkers: each returns { name, run = function(done) } where
--   done(items) or done(nil, err); items: { file, lnum, col, sev = "E"|"W", code?, msg }
---------------------------------------------------------------------------

local function simple_checker(name, bin_name, cmd, cwd, parse)
	return {
		name = name,
		run = function(done)
			local bin = find_bin(bin_name)
			if not bin then
				return done(nil, bin_name .. " is not installed")
			end
			vim.system(cmd(bin), { cwd = cwd, text = true }, function(out)
				vim.schedule(function()
					done(parse(out))
				end)
			end)
		end,
	}
end

-- Python ------------------------------------------------------------------

-- ruff has no severity, so treat the codes that mean "this will not run" as errors
local RUFF_ERRORS = { F821 = true, F822 = true, F823 = true }

local function ruff(root)
	return simple_checker("ruff", "ruff", function(bin)
		return { bin, "check", "--output-format=json", "--exit-zero", "--no-cache", "." }
	end, root, function(out)
		local ok, data = pcall(vim.json.decode, out.stdout)
		if not ok or type(data) ~= "table" then
			return nil, err_text(out, "could not parse output")
		end
		local items = {}
		for _, d in ipairs(data) do
			local code = d.code ~= vim.NIL and d.code or nil
			local is_err = code == nil or RUFF_ERRORS[code] or code:match("^E9")
			items[#items + 1] = {
				file = abspath(root, d.filename),
				lnum = d.location.row,
				col = d.location.column,
				sev = is_err and "E" or "W",
				code = code or "syntax",
				msg = d.message,
			}
		end
		return items
	end)
end

local function pyright(root, python)
	return simple_checker("pyright", "pyright", function(bin)
		return { bin, "--outputjson", "--pythonpath", python }
	end, root, function(out)
		local ok, data = pcall(vim.json.decode, out.stdout)
		if not ok or type(data) ~= "table" or not data.generalDiagnostics then
			return nil, err_text(out, "could not parse output")
		end
		local items = {}
		for _, d in ipairs(data.generalDiagnostics) do
			-- skip "information" (pyright emits thousands of those)
			if d.severity == "error" or d.severity == "warning" then
				items[#items + 1] = {
					file = abspath(root, d.file),
					lnum = d.range.start.line + 1,
					col = d.range.start.character + 1,
					sev = d.severity == "error" and "E" or "W",
					code = d.rule,
					msg = d.message,
				}
			end
		end
		return items
	end)
end

local function mypy(root, python)
	return simple_checker("mypy", "mypy", function(bin)
		return { bin, "--python-executable", python, "-O", "json", "--no-error-summary", "." }
	end, root, function(out)
		local items = {}
		for line in vim.gsplit(out.stdout or "", "\n", { trimempty = true }) do
			local ok, d = pcall(vim.json.decode, line)
			if ok and type(d) == "table" then
				if d.line == -1 then
					return nil, d.message -- whole-run failure, e.g. "Duplicate module named ..."
				end
				if d.severity == "error" then
					items[#items + 1] = {
						file = abspath(root, d.file),
						lnum = d.line,
						col = math.max(d.column + 1, 1),
						sev = "E",
						code = d.code ~= vim.NIL and d.code or nil,
						msg = d.message,
					}
				end
			end
		end
		if #items == 0 and (out.code or 0) > 1 then
			return nil, err_text(out, "mypy failed")
		end
		return items
	end)
end

-- Rust --------------------------------------------------------------------

local function cargo(crate_dir)
	return {
		name = "cargo",
		run = function(done)
			local bin = find_bin("cargo")
			if not bin then
				return done(nil, "cargo is not installed")
			end
			-- rustc paths are relative to the workspace root, which may be above crate_dir
			local loc = vim.system({ bin, "locate-project", "--workspace", "--message-format", "plain" }, {
				cwd = crate_dir,
				text = true,
			}):wait()
			local ws_root = loc.code == 0 and vim.fs.dirname(vim.trim(loc.stdout)) or crate_dir
			local has_clippy = vim.system({ bin, "clippy", "--version" }, { text = true }):wait().code == 0
			local cmd = { bin, has_clippy and "clippy" or "check", "--workspace", "--all-targets", "--message-format=json" }

			vim.system(cmd, { cwd = ws_root, text = true }, function(out)
				vim.schedule(function()
					local items, seen = {}, {}
					for line in vim.gsplit(out.stdout or "", "\n", { trimempty = true }) do
						local ok, d = pcall(vim.json.decode, line)
						local m = ok and type(d) == "table" and d.reason == "compiler-message" and d.message
						if m and (m.level == "error" or m.level == "warning") then
							for _, span in ipairs(m.spans or {}) do
								if span.is_primary then
									local key = span.file_name .. span.line_start .. span.column_start .. m.message
									if not seen[key] then
										seen[key] = true
										items[#items + 1] = {
											file = abspath(ws_root, span.file_name),
											lnum = span.line_start,
											col = span.column_start,
											sev = m.level == "error" and "E" or "W",
											code = m.code ~= vim.NIL and m.code and m.code.code or nil,
											msg = m.message,
										}
									end
									break
								end
							end
						end
					end
					-- a failure that produced no diagnostics (bad Cargo.toml, missing target, ...)
					if #items == 0 and out.code ~= 0 then
						return done(nil, err_text(out, "cargo failed"))
					end
					done(items)
				end)
			end)
		end,
	}
end

-- C / C++ -----------------------------------------------------------------

local C_SOURCE = { c = true, cc = true, cpp = true, cxx = true, ["c++"] = true }
local COMPILER = { "gcc$", "g%+%+$", "^cc$", "^c%+%+$", "clang", "clang%+%+" }

local function is_compiler(word)
	local base = vim.fs.basename(word)
	for _, pat in ipairs(COMPILER) do
		if base:match(pat) then
			return true
		end
	end
	return false
end

local function source_of(args)
	for i = #args, 2, -1 do
		local ext = args[i]:match("%.([%w+]+)$")
		if ext and C_SOURCE[ext:lower()] and args[i - 1] ~= "-o" then
			return args[i]
		end
	end
end

-- compile commands from `make -n -B` (prints every recipe without running it)
local function commands_from_makefiles(makefiles)
	local cmds = {}
	for _, mk in ipairs(makefiles) do
		local dir = vim.fs.dirname(mk)
		local out = vim.system({ "make", "-n", "-B", "-C", dir }, { text = true }):wait(30000)
		for line in vim.gsplit(out.stdout or "", "\n", { trimempty = true }) do
			local args = shell_split(line)
			if #args > 2 and is_compiler(args[1]) and vim.tbl_contains(args, "-c") then
				local src = source_of(args)
				if src and not vim.tbl_contains(args, "assembler-with-cpp") then
					cmds[#cmds + 1] = { directory = dir, arguments = args, file = src }
				end
			end
		end
	end
	return cmds
end

local function commands_from_db(db_path)
	local f = io.open(db_path)
	if not f then
		return {}
	end
	local ok, db = pcall(vim.json.decode, f:read("*a"))
	f:close()
	if not ok or type(db) ~= "table" then
		return {}
	end
	local cmds = {}
	for _, e in ipairs(db) do
		local args = e.arguments or (e.command and shell_split(e.command))
		if args and #args > 1 then
			cmds[#cmds + 1] = { directory = e.directory, arguments = args, file = e.file }
		end
	end
	return cmds
end

-- turn a compile command into one that compiles to /dev/null and writes nothing else
local function check_only(args)
	local out, i = { args[1] }, 2
	local is_clang = vim.fs.basename(args[1]):match("clang") ~= nil
	while i <= #args do
		local a = args[i]
		if a == "-o" or a == "-MF" or a == "-MT" or a == "-MQ" then
			i = i + 1 -- drop flag and its value
		elseif a:match("^%-o.") or a:match("^%-M[FTQ].") or a:match("^%-M[MD]*D?$") or a == "-MP" or a == "-MG" then
			-- drop -oFILE, -MFfile, -MD, -MMD, -MP ...
		elseif a == "-c" or a:match("^%-Wa,") or a:match("^%-save%-temps") then
			-- -c is re-added below; -Wa,-a... would write listing files
		elseif a:match("^%-fdiagnostics%-color") or a:match("^%-fcolor%-diagnostics") then
			-- we need plain output
		else
			out[#out + 1] = a
		end
		i = i + 1
	end
	vim.list_extend(out, { "-c", "-o", "/dev/null" })
	if is_clang then
		vim.list_extend(out, { "-fno-color-diagnostics", "-fno-caret-diagnostics" })
	else
		vim.list_extend(out, { "-fdiagnostics-plain-output", "-fdiagnostics-color=never" })
	end
	return out
end

local function c_checker(root, source)
	return {
		name = "c",
		run = function(done)
			local cmds = source.db and commands_from_db(source.db) or commands_from_makefiles(source.makefiles)
			if #cmds == 0 then
				return done({}) -- no C translation units here
			end

			-- the toolchain has to exist to check anything
			local missing = {}
			for _, c in ipairs(cmds) do
				local cc = c.arguments[1]
				if missing[cc] == nil then
					missing[cc] = vim.fn.exepath(cc) == ""
				end
			end
			for cc, is_missing in pairs(missing) do
				if is_missing then
					return done(nil, cc .. " is not installed (needed for the " .. #cmds .. " C files in this project)")
				end
			end

			local jobs = vim.tbl_map(function(c)
				return { cmd = check_only(c.arguments), cwd = c.directory, file = c.file }
			end, cmds)

			local items, seen = {}, {}
			run_pool(jobs, math.max(2, vim.uv.available_parallelism()), function(job, out)
				for line in vim.gsplit(out.stderr or "", "\n", { trimempty = true }) do
					local file, lnum, col, sev, msg = line:match("^(.-):(%d+):(%d+): ([%a ]-): (.*)$")
					if not file then
						file, lnum, sev, msg = line:match("^(.-):(%d+): ([%a ]-): (.*)$")
						col = "1"
					end
					if file and (sev == "error" or sev == "fatal error" or sev == "warning") then
						local code = msg:match("%s%[(%-W[^%]]+)%]$")
						if code then
							msg = msg:sub(1, -(#code + 4))
						end
						local path = abspath(job.cwd, file)
						-- headers are seen by many translation units: report each problem once
						local key = path .. ":" .. lnum .. ":" .. col .. msg
						if not seen[key] then
							seen[key] = true
							items[#items + 1] = {
								file = path,
								lnum = tonumber(lnum),
								col = tonumber(col),
								sev = sev == "warning" and "W" or "E",
								code = code,
								msg = msg,
							}
						end
					end
				end
			end, function()
				done(items)
			end)
		end,
	}
end

---------------------------------------------------------------------------
-- detection
---------------------------------------------------------------------------

local function detect(opts)
	local buf_ft = vim.bo.filetype
	local repo = vim.fs.root(0, ".git") or vim.fn.getcwd()
	local checkers = {}

	-- Python
	local py_root = vim.fs.root(0, PY_MARKERS)
	if not py_root then
		for _, m in ipairs(PY_MARKERS) do
			if vim.uv.fs_stat(vim.fs.joinpath(repo, m)) then
				py_root = repo
				break
			end
		end
	end
	if not py_root and buf_ft == "python" then
		py_root = repo
	end
	if py_root then
		local python = find_python(py_root)
		vim.list_extend(checkers, { ruff(py_root), pyright(py_root, python) })
		if opts.mypy then
			checkers[#checkers + 1] = mypy(py_root, python)
		end
	end

	-- Rust
	local crate = vim.fs.root(0, "Cargo.toml")
	if not crate and vim.uv.fs_stat(vim.fs.joinpath(repo, "Cargo.toml")) then
		crate = repo
	end
	if crate then
		checkers[#checkers + 1] = cargo(crate)
	end

	-- C / C++: an existing compile_commands.json wins, otherwise dry-run the Makefiles
	local dbs = scan(repo, function(n)
		return n == "compile_commands.json"
	end)
	if #dbs > 0 then
		checkers[#checkers + 1] = c_checker(repo, { db = dbs[1] })
	else
		local makefiles = scan(repo, function(n)
			return n == "Makefile" or n == "makefile" or n == "GNUmakefile"
		end)
		if #makefiles > 0 and vim.fn.executable("make") == 1 then
			checkers[#checkers + 1] = c_checker(repo, { makefiles = makefiles })
		end
	end

	return repo, checkers
end

---------------------------------------------------------------------------
-- picker
---------------------------------------------------------------------------

---@param opts? { all?: boolean, mypy?: boolean }
---  all:  include warnings (default: errors only)
---  mypy: also run mypy over Python projects
function M.pick(opts)
	opts = opts or {}
	local fzf = require("fzf-lua")
	local ansi = fzf.utils.ansi_codes
	local repo, checkers = detect(opts)

	if #checkers == 0 then
		vim.notify("Workspace errors: no Python, Rust or C project found in " .. repo, vim.log.levels.WARN)
		return
	end

	local names = vim.tbl_map(function(c)
		return c.name
	end, checkers)

	local function format(source, it)
		local sev = it.sev == "E" and ansi.red("E") or ansi.yellow("W")
		local code = it.code and " " .. ansi.blue("[" .. it.code .. "]") or ""
		return string.format(
			"%s:%d:%d: %s %s %s%s",
			vim.fs.relpath(repo, it.file) or it.file,
			it.lnum,
			it.col,
			sev,
			ansi.magenta(source),
			one_line(it.msg),
			code
		)
	end

	local contents = function(fzf_cb)
		local pending, summary = #checkers, {}
		for _, checker in ipairs(checkers) do
			checker.run(function(items, err)
				if not items then
					summary[#summary + 1] = checker.name .. " failed"
					vim.notify(checker.name .. ": " .. err, vim.log.levels.WARN)
				else
					local n = 0
					for _, it in ipairs(items) do
						if opts.all or it.sev == "E" then
							fzf_cb(format(checker.name, it))
							n = n + 1
						end
					end
					summary[#summary + 1] = checker.name .. " " .. n
				end
				pending = pending - 1
				if pending == 0 then
					fzf_cb() -- close the stream
					vim.notify("Workspace problems: " .. table.concat(summary, ", "), vim.log.levels.INFO)
				end
			end)
		end
	end

	fzf.fzf_exec(contents, {
		prompt = (opts.all and "Workspace problems" or "Workspace errors") .. "> ",
		cwd = repo,
		previewer = "builtin",
		actions = fzf.defaults.actions.files,
		winopts = {
			title = " " .. vim.fs.basename(repo) .. " (" .. table.concat(names, ", ") .. ") ",
			-- preview below the list so the messages get the full width
			preview = { layout = "vertical", vertical = "down:45%" },
		},
		fzf_opts = { ["--multi"] = true },
	})
end

M._test = { shell_split = shell_split, check_only = check_only, detect = detect }

return M
