--[[
	Constipated Hub | RoChess  (Rayfield Gen2)
	Engine + autoplay + best-move arrows
	Lógica baseada nos módulos do próprio jogo (Chess.Engine / Bot / VortexBot)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- ============================================================================
-- CONFIG GERAL (tudo centralizado aqui)
-- ============================================================================
local CFG = {
	TITLE = "Constipated Hub",
	RAYFIELD_URL = "https://sirius.menu/gen2", -- Gen2 estável (oficial)
	THEME = "amethyst", -- default | cobalt | ember | amethyst | frost | rose
	DEPTH = 16,
	SECONDS = 0.85,
	CHILD_DEPTH = 8,
	CHILD_SECONDS = 0.06,
	VK_SHIFT = 160,
	PROMO = { q = 5, r = 4, b = 3, n = 2 },
	ARROW_1 = Color3.fromRGB(129, 182, 76),
	ARROW_2 = Color3.fromRGB(96, 156, 240),
	ARROW_3 = Color3.fromRGB(240, 200, 70),
	-- true  = score do Bot.analyse é relativo a quem joga (negamax, o mais comum)
	-- false = score já é relativo às brancas
	-- Se o "Eval" aparecer com o sinal invertido, troque este valor.
	SCORE_SIDE_TO_MOVE = true,
	PLAY_RETRY_AFTER = 2.5, -- s sem o lance registrar até tentar de novo
	-- Remote do matchmaking: ReplicatedStorage.Chess[REMOTE_FOLDER][REMOTE_NAME]
	-- (nomes ofuscados; se o jogo atualizar, é só trocar aqui)
	REMOTE_FOLDER = "e82cc89bd4",
	REMOTE_NAME = "22c439ef1d",
	LEAVE_TO_QUEUE_WAIT = 1.0, -- s entre leaveGame e queue
	REQUEUE_AFTER = 60, -- s sem partida (e sem jogo) até chamar queue de novo
	TIME_CONTROLS = { "1+0", "2+1", "3+0", "3+2", "5+0", "10+0" },
}

local PRESETS = {
	legit = {
		source = "local", mode = "elo", elo = 1450, noise = 0.38, blunder = 0.08,
		delayMin = 4.5, delayMax = 11, secondBestChance = 0.18,
	},
	smart = {
		source = "local", mode = "elo", elo = 1750, noise = 0.18, blunder = 0.03,
		delayMin = 2.2, delayMax = 6.5, secondBestChance = 0.10,
	},
	raj = {
		source = "vortex", mode = "best", elo = 2200, noise = 0, blunder = 0,
		delayMin = 0.4, delayMax = 1.4, secondBestChance = 0,
	},
}

local PRESET_LABEL = { legit = "Legit", smart = "Smart", raj = "Raj (Strong)" }
local LABEL_PRESET = { ["Legit"] = "legit", ["Smart"] = "smart", ["Raj (Strong)"] = "raj" }

-- ============================================================================
-- Estado global (sobrevive a re-execução)
-- ============================================================================
local GENV = _G

-- Re-executar = fecha a instância antiga (loop, setas e janela) e roda a nova.
-- A instância antiga deixou sua função de unload guardada em _G.
if type(GENV.__ConstipatedUnload) == "function" then
	pcall(GENV.__ConstipatedUnload)
	GENV.__ConstipatedUnload = nil
end
GENV.__ConstipatedRoChessGen = (GENV.__ConstipatedRoChessGen or 0) + 1
local GEN = GENV.__ConstipatedRoChessGen
-- segurança extra: se sobrou janela de uma versão que não guardou o unload
if GENV.__ConstipatedWindow then
	pcall(function()
		GENV.__ConstipatedWindow:Unload()
	end)
	GENV.__ConstipatedWindow = nil
end

local function alive()
	return GENV.__ConstipatedRoChessGen == GEN
end

local RUNTIME = GENV.__ConstipatedRoChess or {}
RUNTIME.SHOW_ARROW = RUNTIME.SHOW_ARROW ~= false
RUNTIME.ARROWS = math.clamp(tonumber(RUNTIME.ARROWS) or 3, 1, 3)
RUNTIME.AUTO = RUNTIME.AUTO == true
RUNTIME.HUMANIZE = RUNTIME.HUMANIZE ~= false
RUNTIME.SOURCE = RUNTIME.SOURCE == "vortex" and "vortex" or "local"
RUNTIME.MODE = RUNTIME.MODE == "best" and "best" or "elo"
RUNTIME.ELO = tonumber(RUNTIME.ELO) or 1750
RUNTIME.NOISE = tonumber(RUNTIME.NOISE) or 0.18
RUNTIME.BLUNDER = tonumber(RUNTIME.BLUNDER) or 0.03
RUNTIME.DELAY_MIN = math.clamp(tonumber(RUNTIME.DELAY_MIN) or 2.2, 0, 20)
RUNTIME.DELAY_MAX = math.clamp(tonumber(RUNTIME.DELAY_MAX) or 6.5, 0, 20)
RUNTIME.SECOND_BEST = tonumber(RUNTIME.SECOND_BEST) or 0.10
RUNTIME.STYLE = RUNTIME.STYLE or "smart"
RUNTIME.SMART_CLOCK = RUNTIME.SMART_CLOCK ~= false -- joga mais rápido com pouco tempo no relógio
RUNTIME.AUTOQ = RUNTIME.AUTOQ == true -- auto buscar partida
RUNTIME.TC = type(RUNTIME.TC) == "string" and RUNTIME.TC or "3+2"
RUNTIME.QUEUE_DELAY = math.clamp(tonumber(RUNTIME.QUEUE_DELAY) or 2, 0, 15)
GENV.__ConstipatedRoChess = RUNTIME

local S = {
	ply = -1,
	reqId = 0,
	sessionId = nil,
	best = nil, san = nil, score = 0, depth = 0, whiteEval = 0,
	second = nil, secondSan = nil,
	third = nil, thirdSan = nil,
	busy = false,
	thinkAt = 0,
	moving = false,
	playedPly = nil,
	playedAt = 0,
	queueing = false, -- fluxo leave→queue em andamento
	queueSid = nil, -- partida que já disparou o fluxo
	queuedAt = -1e9, -- os.clock() do último queue
	status = "loading",
}
GENV.__ConstipatedRoChessState = S

-- ============================================================================
-- Rayfield Gen2
-- ============================================================================
local Rayfield
do
	local ok, res = pcall(function()
		return loadstring(game:HttpGet(CFG.RAYFIELD_URL))()
	end)
	if ok and res then
		Rayfield = res
	end
end
if not Rayfield then
	warn("[" .. CFG.TITLE .. "] Rayfield Gen2 falhou ao carregar")
	return
end

-- ============================================================================
-- Módulos do jogo
-- ============================================================================
local Chess = ReplicatedStorage:WaitForChild("Chess", 15)
local Client = ReplicatedStorage:WaitForChild("ChessClient", 15)
if not Chess or not Client then
	warn("[" .. CFG.TITLE .. "] Módulos do xadrez não encontrados — entre no RoChess primeiro")
	return
end

local function safeRequire(parent, name)
	local mod = parent:WaitForChild(name, 10)
	if not mod then
		warn("[" .. CFG.TITLE .. "] módulo ausente: " .. name)
		return nil
	end
	local ok, res = pcall(require, mod)
	if not ok then
		warn("[" .. CFG.TITLE .. "] erro ao carregar " .. name .. ": " .. tostring(res))
		return nil
	end
	return res
end

local Engine = safeRequire(Chess, "Engine")
local Bot = safeRequire(Chess, "Bot")
local VortexBot = safeRequire(Chess, "VortexBot")
local App = safeRequire(Client, "App")
if not (Engine and Bot and App) then
	return
end

-- ============================================================================
-- Janela (criada cedo pra notify() funcionar em qualquer lugar)
-- ============================================================================
local Window = Rayfield:CreateWindow({
	name = CFG.TITLE,
	subtitle = "RoChess",
	theme = CFG.THEME,
	sidebarLayout = true,
	configuration = {
		autoSave = true,
		autoLoad = true,
		fileName = "RoChess",
		customFolder = "ConstipatedHub",
	},
})
GENV.__ConstipatedWindow = Window

local function notify(text, dur)
	pcall(function()
		Window:Notify({ title = CFG.TITLE, content = tostring(text), duration = dur or 2 })
	end)
end

-- ============================================================================
-- Helpers
-- ============================================================================
local function sideToMove(fen)
	return type(fen) == "string" and fen:match("^%S+%s+(%a)") or "w"
end

-- converte score do engine para perspectiva das brancas (pra exibir)
local function toWhite(score, stm)
	if CFG.SCORE_SIDE_TO_MOVE then
		return stm == "w" and score or -score
	end
	return score
end

-- valor de um lance (score da posição filha) do ponto de vista de quem moveu
local function valueForMover(childScore, moverIsWhite)
	if CFG.SCORE_SIDE_TO_MOVE then
		return -childScore -- na posição filha quem joga é o oponente
	end
	return moverIsWhite and childScore or -childScore
end

local function evalText(score)
	local abs = math.abs(score)
	if abs >= 29900 then
		local n = math.max(1, math.floor((30000 - abs) / 100 + 0.5))
		return string.format("M%d %s", n, score > 0 and "W" or "B")
	end
	return string.format("%s%.2f", score >= 0 and "+" or "", score / 100)
end

-- ============================================================================
-- Setas no tabuleiro
-- ============================================================================
local ARROW_KEYS = { "ch1", "ch2", "ch3" }

local function clearArrows()
	local board = App.board
	if not board or type(board.setArrow) ~= "function" then
		return
	end
	for _, key in ipairs(ARROW_KEYS) do
		pcall(function()
			board:setArrow(key, nil)
			board:setTint(key, nil)
		end)
	end
	pcall(function()
		board:setArrow("rocheese", nil)
		board:setTint("rocheese", nil)
	end)
end

local function drawArrow(key, uci, color, tint)
	local board = App.board
	if not board or type(uci) ~= "string" or #uci < 4 then
		return
	end
	local from = Engine.algToIndex64(uci:sub(1, 2))
	local to = Engine.algToIndex64(uci:sub(3, 4))
	if not from or not to then
		return
	end
	pcall(function()
		board:setArrow(key, from, to, color, 0.12)
		if tint then
			board:setTint(key, to, color, 0.26)
		end
	end)
end

local function refreshArrows()
	clearArrows()
	if not RUNTIME.SHOW_ARROW then
		return
	end
	if S.best then
		drawArrow("ch1", S.best, CFG.ARROW_1, true)
	end
	if S.second and RUNTIME.ARROWS >= 2 then
		drawArrow("ch2", S.second, CFG.ARROW_2, false)
	end
	if S.third and RUNTIME.ARROWS >= 3 then
		drawArrow("ch3", S.third, CFG.ARROW_3, false)
	end
end

-- ============================================================================
-- Engine
-- ============================================================================
-- Descarrega tudo desta instância. Fica guardada em _G pra próxima execução chamar.
local function unloadHub()
	if GENV.__ConstipatedRoChessGen == GEN then
		GENV.__ConstipatedRoChessGen = GEN + 1 -- faz o loop principal parar
	end
	clearArrows()
	pcall(function()
		Window:Unload()
	end)
	if GENV.__ConstipatedWindow == Window then
		GENV.__ConstipatedWindow = nil
	end
	if GENV.__ConstipatedUnload == unloadHub then
		GENV.__ConstipatedUnload = nil
	end
end
GENV.__ConstipatedUnload = unloadHub

local function buildEngine(startFen, moves)
	local engine = Engine.new(startFen)
	for _, uci in ipairs(moves) do
		local mv = engine:moveFromUci(uci)
		if not mv then
			return nil
		end
		engine:play(mv)
	end
	return engine
end

local function sanOf(engine, uci)
	if not engine or not uci then
		return nil
	end
	local want = string.lower(uci)
	for _, mv in engine:legalMoves() do
		local u = engine:moveToUci(mv)
		if u and string.lower(u) == want then
			return engine:moveToSan(mv)
		end
	end
	return nil
end

local function analyseBest(startFen, moves)
	if RUNTIME.SOURCE == "vortex" and VortexBot then
		local ok, res = pcall(VortexBot.analyse, startFen, moves, CFG.SECONDS, CFG.DEPTH)
		if ok and type(res) == "table" and res.best then
			return res
		end
	end
	local ok, res = pcall(Bot.analyse, startFen, moves, CFG.SECONDS, CFG.DEPTH)
	if ok and type(res) == "table" then
		return res
	end
	return nil
end

-- Ranking do 2º/3º melhor lance.
-- (CORRIGIDO: a versão antiga jogava o lance na posição INICIAL em vez da atual,
--  e ignorava de quem era o score. Agora parte da FEN atual e normaliza o score.)
local function rankContinuations(startFen, moves, skipUci, isStale)
	local engine = buildEngine(startFen, moves)
	if not engine then
		return nil
	end
	local fen0 = engine:getFen()
	local moverIsWhite = sideToMove(fen0) == "w"
	local skip = skipUci and string.lower(skipUci) or nil
	local scored = {}

	for _, mv in engine:legalMoves() do
		if isStale() then
			return nil
		end
		local uci = engine:moveToUci(mv)
		if uci and string.lower(uci) ~= skip then
			local san = engine:moveToSan(mv)
			local okChild, childFen = pcall(function()
				local child = Engine.new(fen0)
				local cm = child:moveFromUci(uci)
				if not cm then
					error("lance inválido")
				end
				child:play(cm)
				return child:getFen()
			end)
			if okChild and childFen then
				local okA, cres = pcall(Bot.analyse, childFen, {}, CFG.CHILD_SECONDS, CFG.CHILD_DEPTH)
				if okA and type(cres) == "table" then
					table.insert(scored, {
						uci = uci,
						san = san,
						score = valueForMover(tonumber(cres.score) or 0, moverIsWhite),
					})
				end
			end
			task.wait() -- não trava o frame
		end
	end

	table.sort(scored, function(a, b)
		return a.score > b.score
	end)
	return scored
end

-- ============================================================================
-- Escolha do lance / delay humano
-- ============================================================================
local function pickMove(session)
	-- às vezes joga o 2º melhor (sensação humana)
	if RUNTIME.MODE ~= "best" and S.second and RUNTIME.SECOND_BEST > 0 then
		if math.random() < RUNTIME.SECOND_BEST then
			return S.second
		end
	end

	if RUNTIME.MODE == "elo" then
		local ok, uci = pcall(Bot.think, session.startFen, table.clone(session.ucis), {
			rating = RUNTIME.ELO,
			noise = RUNTIME.NOISE,
			blunder = RUNTIME.BLUNDER,
			time = 0.65,
			depth = 14,
		})
		if ok and type(uci) == "string" then
			return uci
		end
	end
	return S.best
end

local function pieceCountFromSession(session)
	local n = 0
	pcall(function()
		local fen = session.engine:getFen():match("^%S+")
		for _ in fen:gmatch("[pnbrqkPNBRQK]") do
			n = n + 1
		end
	end)
	return n
end

local function humanDelay(session)
	local lo = math.min(RUNTIME.DELAY_MIN, RUNTIME.DELAY_MAX)
	local hi = math.max(RUNTIME.DELAY_MIN, RUNTIME.DELAY_MAX)
	local base = lo + math.random() * math.max(0.05, hi - lo)

	if session then
		local pcs = pieceCountFromSession(session)
		if pcs >= 20 then
			base = base + 0.35 + math.random() * 0.55 -- meio-jogo: pensa mais
		elseif pcs <= 10 then
			base = base * 0.72 -- final: mais rápido
		end

		if RUNTIME.SMART_CLOCK and session.clocks and session.myColor then
			local ms = session.clocks[session.myColor]
			if type(ms) == "number" then
				if ms < 15000 then
					base = math.min(base, 0.35 + math.random() * 0.4)
				elseif ms < 30000 then
					base = base * 0.55
				end
			end
		end
	end

	base = base + (math.random() - 0.5) * 0.4
	return math.max(0.15, base)
end

-- ============================================================================
-- Jogar
-- ============================================================================
local function tapInput()
	if not RUNTIME.HUMANIZE then
		return
	end
	if type(keyclick) == "function" then
		if type(isrbxactive) ~= "function" or isrbxactive() then
			pcall(keyclick, CFG.VK_SHIFT)
		end
	end
end

local function playUci(uci)
	local session = App.session
	if not session or session.over then
		return false, "no game"
	end
	if not session:isMyTurn() then
		return false, "not your turn"
	end
	local from = Engine.algToIndex64(uci:sub(1, 2))
	local to = Engine.algToIndex64(uci:sub(3, 4))
	if not from or not to then
		return false, "bad uci"
	end
	local promo = CFG.PROMO[uci:sub(5, 5)] or 0
	local before = #session.ucis
	tapInput()
	local ok = false
	pcall(function()
		ok = App.onBoardMove(from, to, promo, nil)
	end)
	if not ok or #session.ucis == before then
		pcall(function()
			App.playMove(uci)
		end)
	end
	return true, uci
end

-- Autoplay (CORRIGIDO: antes podia disparar vários lances por ply e re-sortear
-- o 2º melhor a cada tick. Agora escolhe 1 vez por ply, com trava + retry.)
local function autopilotTick(session, ply)
	if not RUNTIME.AUTO then
		return
	end
	if session.over or not session:isMyTurn() then
		return
	end
	if session.viewPly ~= ply or S.busy or not S.best or S.moving then
		return
	end
	if S.playedPly == ply and (os.clock() - S.playedAt) < CFG.PLAY_RETRY_AFTER then
		return
	end
	if os.clock() < S.thinkAt then
		return
	end

	S.moving = true
	task.spawn(function()
		local uci = pickMove(session)
		if alive() and type(uci) == "string" and RUNTIME.AUTO
			and App.session == session and not session.over
			and session:isMyTurn() and #session.ucis == ply then
			S.playedPly = ply
			S.playedAt = os.clock()
			playUci(uci)
		end
		S.moving = false
	end)
end

local function playNow()
	local session = App.session
	if not session then
		S.status = "no game"
		return
	end
	if S.busy or not S.best then
		S.status = "engine thinking"
		return
	end
	local uci = pickMove(session)
	if type(uci) ~= "string" then
		S.status = "no move"
		return
	end
	local ok, err = playUci(uci)
	S.status = ok and ("played " .. tostring(err)) or tostring(err)
end

local function copyFen()
	local session = App.session
	if not session then
		S.status = "no game"
		return
	end
	local fen = session.engine:getFen()
	local sans = table.concat(session.sans, " ")
	if type(setclipboard) == "function" then
		pcall(setclipboard, fen .. "\n" .. sans)
		S.status = "FEN copied"
	else
		S.status = "setclipboard indisponível"
	end
end

local function startBotGame()
	local ok, err = pcall(function()
		App.startBotGame("jasper", "white")
	end)
	S.status = ok and "bot game started" or tostring(err)
end

-- ============================================================================
-- UI (Rayfield Gen2)
-- ============================================================================
-- ---- Auto Queue (matchmaking) ---------------------------------------------
local MatchRemote
local warnedRemote = false

local function getMatchRemote()
	if MatchRemote and MatchRemote.Parent then
		return MatchRemote
	end
	local folder = Chess:FindFirstChild(CFG.REMOTE_FOLDER)
	MatchRemote = folder and folder:FindFirstChild(CFG.REMOTE_NAME) or nil
	if not MatchRemote and not warnedRemote then
		warnedRemote = true
		warn("[" .. CFG.TITLE .. "] remote de matchmaking não encontrado — atualize REMOTE_FOLDER/REMOTE_NAME")
	end
	return MatchRemote
end

local function fireMatch(payload)
	local remote = getMatchRemote()
	if not remote then
		S.status = "remote não encontrado"
		return false
	end
	return pcall(function()
		remote:FireServer(payload)
	end)
end

-- needLeave = true: sai da partida atual antes de entrar na fila
local function leaveAndQueue(needLeave, delay)
	if S.queueing then
		return
	end
	S.queueing = true
	task.spawn(function()
		if delay and delay > 0 then
			S.status = string.format("buscando partida em %.1fs…", delay)
			task.wait(delay)
		end
		if not alive() then
			S.queueing = false
			return
		end
		if needLeave then
			fireMatch({ type = "leaveGame" })
			task.wait(CFG.LEAVE_TO_QUEUE_WAIT)
		end
		if alive() then
			if fireMatch({ type = "queue", tc = RUNTIME.TC }) then
				S.queuedAt = os.clock()
				S.status = "na fila (" .. RUNTIME.TC .. ")"
			end
		end
		S.queueing = false
	end)
end

local TabPlay = Window:CreateTab({ name = "Play" })
local TabEngine = Window:CreateTab({ name = "Engine" })
local TabVisual = Window:CreateTab({ name = "Visuals" })
local TabMisc = Window:CreateTab({ name = "Misc" })

local UI = {}
local loading = true -- true até todos os elementos serem criados (callbacks da config salva)

local function userEdit()
	-- marca como "custom" só quando é o usuário mexendo
	if not loading then
		RUNTIME.STYLE = "custom"
	end
end

local function opt(v)
	return type(v) == "table" and v[1] or v
end

local function applyPreset(name)
	local p = PRESETS[name]
	if not p then
		return
	end
	RUNTIME.STYLE = name
	RUNTIME.SOURCE = p.source
	RUNTIME.MODE = p.mode
	RUNTIME.ELO = p.elo
	RUNTIME.NOISE = p.noise
	RUNTIME.BLUNDER = p.blunder
	RUNTIME.DELAY_MIN = p.delayMin
	RUNTIME.DELAY_MAX = p.delayMax
	RUNTIME.SECOND_BEST = p.secondBestChance
	S.ply = -1
	S.status = name .. " preset"

	-- move os controles pra refletir o preset (Set(v, true) = não dispara callback)
	pcall(function()
		UI.source:Set(p.source == "vortex" and "Vortex (Server)" or "Local", true)
		UI.mode:Set(p.mode == "best" and "Always Best" or "ELO Persona", true)
		UI.elo:Set(p.elo, true)
		UI.noise:Set(math.floor(p.noise * 100), true)
		UI.blunder:Set(math.floor(p.blunder * 100), true)
		UI.delayMin:Set(p.delayMin, true)
		UI.delayMax:Set(p.delayMax, true)
		UI.second:Set(math.floor(p.secondBestChance * 100), true)
	end)
end

-- ---- Play ------------------------------------------------------------------
TabPlay:CreateSection({ name = "Status" })

UI.status = TabPlay:CreateText({ name = "Engine", text = "Carregando…" })

TabPlay:CreateSection({ name = "Controle" })

UI.auto = TabPlay:CreateToggle({
	name = "Autoplay",
	description = "Joga sozinho na sua vez, com delay humano.",
	flag = "Autoplay",
	value = RUNTIME.AUTO,
	callback = function(v)
		RUNTIME.AUTO = v
		S.playedPly = nil
		S.thinkAt = os.clock() + (v and humanDelay(App.session) or 0)
		S.status = v and "autopilot on" or "autopilot off"
		if not loading then
			notify(S.status)
		end
	end,
})

TabPlay:CreateButton({
	name = "Play Best Move Now",
	callback = function()
		playNow()
		notify(S.status)
	end,
})

TabPlay:CreateKeybind({
	name = "Keybind: Play Move",
	value = Enum.KeyCode.P,
	flag = "KeyPlay",
	callback = function()
		playNow()
	end,
})

TabPlay:CreateKeybind({
	name = "Keybind: Toggle Autoplay",
	value = Enum.KeyCode.O,
	flag = "KeyAuto",
	callback = function()
		pcall(function()
			UI.auto:Set(not RUNTIME.AUTO) -- dispara o callback do toggle
		end)
	end,
})

TabPlay:CreateButton({
	name = "Start Bot Practice Game",
	callback = function()
		startBotGame()
		notify(S.status)
	end,
})

TabPlay:CreateSection({ name = "Auto Queue" })

UI.autoq = TabPlay:CreateToggle({
	name = "Auto Buscar Partida",
	description = "Quando a partida acabar: sai (leaveGame) e entra na fila (queue).",
	flag = "AutoQueue",
	value = RUNTIME.AUTOQ,
	callback = function(v)
		RUNTIME.AUTOQ = v
		if not loading then
			notify(v and "auto queue ON" or "auto queue OFF")
		end
	end,
})

UI.tc = TabPlay:CreateDropdown({
	name = "Time Control",
	options = CFG.TIME_CONTROLS,
	value = RUNTIME.TC,
	flag = "TimeControl",
	callback = function(v)
		RUNTIME.TC = opt(v) or RUNTIME.TC
	end,
})

UI.queueDelay = TabPlay:CreateSlider({
	name = "Delay Antes de Buscar",
	range = { 0, 15 },
	increment = 0.5,
	value = RUNTIME.QUEUE_DELAY,
	suffix = "s",
	flag = "QueueDelay",
	callback = function(v)
		RUNTIME.QUEUE_DELAY = v
	end,
})

TabPlay:CreateButton({
	name = "Buscar Partida Agora",
	callback = function()
		leaveAndQueue(App.session ~= nil, 0)
		notify("buscando " .. RUNTIME.TC)
	end,
})

TabPlay:CreateSection({ name = "Estilo" })

UI.preset = TabPlay:CreateDropdown({
	name = "Style Preset",
	options = { "Legit", "Smart", "Raj (Strong)" },
	value = PRESET_LABEL[RUNTIME.STYLE] or "Smart",
	flag = "Preset",
	callback = function(v)
		local name = LABEL_PRESET[opt(v)]
		if not name then
			return
		end
		if loading then
			-- carregando config salva: os sliders restauram os valores sozinhos
			RUNTIME.STYLE = name
			return
		end
		applyPreset(name)
		notify("Preset: " .. PRESET_LABEL[name])
	end,
})

UI.delayMin = TabPlay:CreateSlider({
	name = "Delay Min",
	range = { 0, 15 },
	increment = 0.1,
	value = RUNTIME.DELAY_MIN,
	suffix = "s",
	flag = "DelayMin",
	callback = function(v)
		RUNTIME.DELAY_MIN = v
		if RUNTIME.DELAY_MAX < v then
			RUNTIME.DELAY_MAX = v
			if UI.delayMax then
				pcall(function()
					UI.delayMax:Set(v, true)
				end)
			end
		end
		userEdit()
	end,
})

UI.delayMax = TabPlay:CreateSlider({
	name = "Delay Max",
	range = { 0, 15 },
	increment = 0.1,
	value = RUNTIME.DELAY_MAX,
	suffix = "s",
	flag = "DelayMax",
	callback = function(v)
		RUNTIME.DELAY_MAX = math.max(v, RUNTIME.DELAY_MIN)
		userEdit()
	end,
})

TabPlay:CreateToggle({
	name = "Smart Clock",
	description = "Joga mais rápido quando o tempo no relógio está baixo.",
	flag = "SmartClock",
	value = RUNTIME.SMART_CLOCK,
	callback = function(v)
		RUNTIME.SMART_CLOCK = v
	end,
})

UI.second = TabPlay:CreateSlider({
	name = "2nd Best Move Chance",
	range = { 0, 40 },
	increment = 1,
	value = math.floor(RUNTIME.SECOND_BEST * 100),
	suffix = "%",
	flag = "SecondBest",
	callback = function(v)
		RUNTIME.SECOND_BEST = v / 100
		userEdit()
	end,
})

TabPlay:CreateToggle({
	name = "Humanize Input",
	description = "Dá um toque de Shift antes de mover.",
	flag = "Humanize",
	value = RUNTIME.HUMANIZE,
	callback = function(v)
		RUNTIME.HUMANIZE = v
	end,
})

-- ---- Engine ----------------------------------------------------------------
UI.source = TabEngine:CreateDropdown({
	name = "Engine Source",
	options = { "Local", "Vortex (Server)" },
	value = RUNTIME.SOURCE == "vortex" and "Vortex (Server)" or "Local",
	flag = "Source",
	callback = function(v)
		RUNTIME.SOURCE = (opt(v) == "Vortex (Server)") and "vortex" or "local"
		S.ply = -1
		userEdit()
	end,
})

UI.mode = TabEngine:CreateDropdown({
	name = "Play Mode",
	options = { "Always Best", "ELO Persona" },
	value = RUNTIME.MODE == "best" and "Always Best" or "ELO Persona",
	flag = "Mode",
	callback = function(v)
		RUNTIME.MODE = (opt(v) == "Always Best") and "best" or "elo"
		userEdit()
	end,
})

UI.elo = TabEngine:CreateSlider({
	name = "ELO Rating (persona)",
	range = { 800, 2800 },
	increment = 50,
	value = RUNTIME.ELO,
	flag = "Elo",
	callback = function(v)
		RUNTIME.ELO = v
		userEdit()
	end,
})

UI.noise = TabEngine:CreateSlider({
	name = "Noise",
	range = { 0, 60 },
	increment = 1,
	value = math.floor(RUNTIME.NOISE * 100),
	suffix = "%",
	flag = "Noise",
	callback = function(v)
		RUNTIME.NOISE = v / 100
		userEdit()
	end,
})

UI.blunder = TabEngine:CreateSlider({
	name = "Blunder Chance",
	range = { 0, 25 },
	increment = 1,
	value = math.floor(RUNTIME.BLUNDER * 100),
	suffix = "%",
	flag = "Blunder",
	callback = function(v)
		RUNTIME.BLUNDER = v / 100
		userEdit()
	end,
})

-- ---- Visuals ---------------------------------------------------------------
TabVisual:CreateToggle({
	name = "Show Best Move Arrows",
	flag = "ShowArrows",
	value = RUNTIME.SHOW_ARROW,
	callback = function(v)
		RUNTIME.SHOW_ARROW = v
		if v then
			refreshArrows()
		else
			clearArrows()
		end
	end,
})

TabVisual:CreateSlider({
	name = "Arrows Shown",
	range = { 1, 3 },
	increment = 1,
	value = RUNTIME.ARROWS,
	flag = "ArrowCount",
	callback = function(v)
		RUNTIME.ARROWS = v
		refreshArrows()
	end,
})

TabVisual:CreateColorPicker({
	name = "Best Move Color",
	color = CFG.ARROW_1,
	flag = "Arrow1",
	callback = function(c)
		CFG.ARROW_1 = c
		refreshArrows()
	end,
})

TabVisual:CreateColorPicker({
	name = "2nd Move Color",
	color = CFG.ARROW_2,
	flag = "Arrow2",
	callback = function(c)
		CFG.ARROW_2 = c
		refreshArrows()
	end,
})

TabVisual:CreateColorPicker({
	name = "3rd Move Color",
	color = CFG.ARROW_3,
	flag = "Arrow3",
	callback = function(c)
		CFG.ARROW_3 = c
		refreshArrows()
	end,
})

TabVisual:CreateButton({
	name = "Refresh Arrows Now",
	callback = refreshArrows,
})

TabVisual:CreateButton({
	name = "Clear Arrows",
	callback = clearArrows,
})

-- ---- Misc ------------------------------------------------------------------
TabMisc:CreateButton({
	name = "Copy FEN + Moves",
	callback = function()
		copyFen()
		notify(S.status)
	end,
})

TabMisc:CreateButton({
	name = "Unload Hub",
	callback = unloadHub,
})

TabMisc:CreateText({
	name = "Info",
	text = "Usa Chess.Engine / Bot / VortexBot do jogo\nVerde = melhor · Azul = 2º · Amarelo = 3º\nP = jogar lance · O = ligar/desligar autoplay",
})

loading = false -- config salva já foi aplicada

-- ============================================================================
-- Painel de status ao vivo
-- ============================================================================
local lastStatusText = ""
local function updateStatusUI()
	local lines = { S.status }
	if S.best then
		table.insert(lines, string.format("Best: %s (%s)  ·  Eval %s  ·  d%d",
			S.san or "?", S.best, evalText(S.whiteEval), S.depth))
	end
	if S.second then
		table.insert(lines, string.format("2nd: %s", S.secondSan or S.second))
	end
	if S.third then
		table.insert(lines, string.format("3rd: %s", S.thirdSan or S.third))
	end
	table.insert(lines, RUNTIME.AUTO and "Autoplay: ON" or "Autoplay: OFF")
	table.insert(lines, RUNTIME.AUTOQ and ("Auto Queue: ON (" .. RUNTIME.TC .. ")") or "Auto Queue: OFF")
	local text = table.concat(lines, "\n")
	if text ~= lastStatusText then
		lastStatusText = text
		pcall(function()
			UI.status:Set(text)
		end)
	end
end

-- ============================================================================
-- Loop principal
-- ============================================================================
S.status = "ready"
notify("RoChess carregado — escolha o Style e ligue o Autoplay", 4)

local function resetMoveState()
	S.best, S.san, S.second, S.third = nil, nil, nil, nil
	S.secondSan, S.thirdSan = nil, nil
end

task.spawn(function()
	local lastUI = 0
	while alive() and not Window.unloaded do
		local session = App.session
		local ply = session and #session.ucis or -1
		local sid = session and session.id or nil

		if session and sid ~= S.sessionId then
			S.sessionId = sid
			S.playedPly = nil
			pcall(function()
				Bot.clearTT()
			end)
		end

		if not session and S.ply ~= -1 then
			-- saiu / terminou o jogo
			S.ply = -1
			S.reqId = S.reqId + 1
			S.busy = false
			resetMoveState()
			clearArrows()
			S.status = "no game"
		end

		if session and ply ~= S.ply then
			S.ply = ply
			S.reqId = S.reqId + 1
			local myId = S.reqId
			local function isStale()
				return not alive() or S.reqId ~= myId
			end

			S.thinkAt = os.clock() + humanDelay(session)
			resetMoveState()
			clearArrows()
			S.busy = true
			S.status = "thinking…"

			local startFen = session.startFen
			local moves = table.clone(session.ucis)

			task.spawn(function()
				local res = analyseBest(startFen, moves)
				if isStale() then
					return -- posição já mudou; a análise nova cuida
				end
				S.busy = false
				if type(res) ~= "table" or not res.best then
					S.status = "engine failed"
					return
				end

				local engine = buildEngine(startFen, moves)
				S.best = res.best
				S.score = tonumber(res.score) or 0
				S.depth = tonumber(res.depth) or 0
				S.whiteEval = toWhite(S.score, engine and sideToMove(engine:getFen()) or "w")
				S.san = sanOf(engine, res.best)
				S.status = string.format("ready  %s  d%d", evalText(S.whiteEval), S.depth)
				refreshArrows()

				task.spawn(function()
					local ranked = rankContinuations(startFen, moves, res.best, isStale)
					if isStale() or not ranked then
						return
					end
					S.second = ranked[1] and ranked[1].uci or nil
					S.secondSan = ranked[1] and ranked[1].san or nil
					S.third = ranked[2] and ranked[2].uci or nil
					S.thirdSan = ranked[2] and ranked[2].san or nil
					refreshArrows()
				end)
			end)
		end

		if session then
			autopilotTick(session, ply)
		end

		-- Auto buscar partida
		if RUNTIME.AUTOQ and not S.queueing then
			if session and session.over then
				-- partida acabou: leaveGame → queue (uma vez por partida)
				if S.queueSid ~= sid then
					S.queueSid = sid
					leaveAndQueue(true, RUNTIME.QUEUE_DELAY + math.random() * 1.5)
				end
			elseif not session and (os.clock() - S.queuedAt) > CFG.REQUEUE_AFTER then
				-- fora de partida e sem fila recente: só entra na fila
				leaveAndQueue(false, 0)
			end
		end

		if os.clock() - lastUI > 0.4 then
			lastUI = os.clock()
			updateStatusUI()
		end

		task.wait(0.08)
	end
	clearArrows()
end)

print("[" .. CFG.TITLE .. "] RoChess ready (Rayfield Gen2)")
