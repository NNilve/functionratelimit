--!strict
const Players = game:GetService("Players")
const FunctionRateLimit = {}

export type RateLimitPolicy = {
	MaxCalls: number, -- 65535 max.
	ResetTime: number
}
const DEFAULT_POLICY: RateLimitPolicy = {
	MaxCalls = 10,
	ResetTime = 3
}

export type PlayerCallTimeBufferInfo = {
	RateLimitPolicy: RateLimitPolicy,
	[Player]: buffer -- len: MaxCalls * (8: luau float size) + (2: the oldest written index)
}

const RatelimitFunctionInfo: {PlayerCallTimeBufferInfo} = {}


-- Internal function that handles rate limitation.
-- Doesn't reference any upvalues here
@native
const function RunRateLimit<T..., R...>(
	fn: (Player, T...) -> R...,
	onRateLimited: (Player, T...) -> R...,
	player: Player,
	callTimeBuffers: PlayerCallTimeBufferInfo,
	maxCalls: number,
	resetTime: number,
	...: T...
): R...
	const callTimeBuffer: buffer = callTimeBuffers[player]
	
	const oldestWrittenIndexDataBytePos = maxCalls * 8 -- the next byte after end of buffer
	const now = time()

	const oldestWrittenIndex = buffer.readu16(callTimeBuffer, oldestWrittenIndexDataBytePos)
	const diff = now - buffer.readf64(callTimeBuffer, oldestWrittenIndex * 8)

	if diff >= resetTime then -- bytecode jump. not rate limited.
		const nextOldestWrittenIndex = (oldestWrittenIndex + 1) % maxCalls
		buffer.writef64(callTimeBuffer, oldestWrittenIndex * 8, now)
		buffer.writeu16(callTimeBuffer, oldestWrittenIndexDataBytePos, nextOldestWrittenIndex)
		return fn(player, ...)
	end

	-- not jumping because RATE LIMITED
	return onRateLimited(player, ...)
end


-- setup buffers (when player joins, or a new rate limited function is created)
const function SetupPlayer(player: Player)
	for _, info in ipairs(RatelimitFunctionInfo) do
		const newbuffer = buffer.create(info.RateLimitPolicy.MaxCalls * 8 + 2)
		for i = 1, info.RateLimitPolicy.MaxCalls do
			buffer.writef64(newbuffer, (i - 1) * 8, -math.huge)
		end
		info[player] = newbuffer
	end
end
-- clear player references (when player leaves)
const function RemovePlayer(player: Player)
	for _, info in ipairs(RatelimitFunctionInfo) do
		info[player] = nil
	end
end

Players.PlayerAdded:Connect(SetupPlayer)
Players.PlayerRemoving:Connect(RemovePlayer)

const DEBUG = if script:GetAttribute("debugmode") then {
	CallTimeBuffers = {}
} else nil

function FunctionRateLimit.Ratelimited<T..., R...>(
	fn: (Player, T...) -> (R...), -- the function to rate limit
	onRateLimited: (Player, T...) -> R..., -- calls and returns THIS instead when rate limited
	limitPolicy: RateLimitPolicy?
): (Player, T...) -> (R...)
	const playerCallTimeBuffers: PlayerCallTimeBufferInfo = {
		RateLimitPolicy = if limitPolicy == nil then DEFAULT_POLICY else limitPolicy,
		--[Player] = buffer with size of (MaxCalls * 8 + 2)
	}
	const limitPolicy_MaxCalls = if limitPolicy == nil then DEFAULT_POLICY.MaxCalls else limitPolicy.MaxCalls
	const limitPolicy_ResetTime = if limitPolicy == nil then DEFAULT_POLICY.ResetTime else limitPolicy.ResetTime

	table.insert(RatelimitFunctionInfo, playerCallTimeBuffers)

	for _, player in Players:GetPlayers() do
		task.defer(SetupPlayer, player)
	end
	
	const function callback(player: Player, ...: T...): (R...)
		return RunRateLimit(fn, onRateLimited, player, playerCallTimeBuffers, limitPolicy_MaxCalls, limitPolicy_ResetTime, ...)
	end

	if DEBUG then
		DEBUG.CallTimeBuffers[callback] = playerCallTimeBuffers
	end

	return callback
end

function FunctionRateLimit._GetDebug()
	return DEBUG
end


FunctionRateLimit.DEFAULT_POLICY = FunctionRateLimit.DEFAULT_POLICY

return FunctionRateLimit