local bit = require("bit")
local ffiUtil = require("ffi/util")

local _iterations = 75000
local _minimum_iterations = 10000
local _salt_length = 16
local _key_length = 32
local _crypto
local _random_available = false

local function djb2_hash(str)
	local hash = 5381
	for i = 1, #str do
		local byte = str:byte(i)
		hash = bit.bxor(hash * 33 + byte, 0xFFFFFFFF)
	end
	return tostring(hash)
end

local function random_bytes(length)
	local file = io.open("/dev/urandom", "rb")
	if not file then
		return nil
	end
	local bytes = file:read(length)
	file:close()
	if not bytes or #bytes ~= length then
		return nil
	end
	return bytes
end

local function to_hex(value)
	return (value:gsub(".", function(byte)
		return string.format("%02x", byte:byte())
	end))
end

local function from_hex(value)
	if type(value) ~= "string" or #value % 2 ~= 0 or value:find("[^%x]") then
		return nil
	end
	return (value:gsub("..", function(byte)
		return string.char(tonumber(byte, 16))
	end))
end

local function derive(password, salt, iterations)
	return _crypto.pbkdf2_hmac_sha1(password, salt, iterations, _key_length)
end

local function new_verifier(password)
	local salt = random_bytes(_salt_length)
	if not salt then
		return nil
	end
	local ok, digest = pcall(derive, password, salt, _iterations)
	if not ok or type(digest) ~= "string" or #digest ~= _key_length then
		return nil
	end
	return {
		algorithm = "pbkdf2-hmac-sha1",
		iterations = _iterations,
		salt = to_hex(salt),
		digest = to_hex(digest),
	}
end

local function constant_time_equal(a, b)
	if #a ~= #b then
		return false
	end
	local difference = 0
	for i = 1, #a do
		if a:byte(i) ~= b:byte(i) then
			difference = 1
		end
	end
	return difference == 0
end

local function verify_verifier(password, stored)
	if not _crypto or stored.algorithm ~= "pbkdf2-hmac-sha1"
		or type(stored.iterations) ~= "number"
		or stored.iterations % 1 ~= 0
		or stored.iterations < _minimum_iterations
		or stored.iterations > 1000000 then
		return false
	end
	local salt = from_hex(stored.salt)
	local digest = from_hex(stored.digest)
	if not salt or #salt ~= _salt_length or not digest or #digest ~= _key_length then
		return false
	end
	local ok, candidate = pcall(derive, password, salt, stored.iterations)
	if not ok or type(candidate) ~= "string" then
		return nil, "crypto-unavailable"
	end
	return constant_time_equal(candidate, digest)
end

local function normalize_path(path)
	if not path or path == "" then
		return nil
	end
	return ffiUtil.realpath(path) or path
end

local FolderLockHasher = {
	normalize = normalize_path,
}

function FolderLockHasher.initialize()
	_crypto = nil
	_random_available = false
	local ok, crypto = pcall(require, "ffi/crypto")
	if ok and type(crypto) == "table" and type(crypto.pbkdf2_hmac_sha1) == "function" then
		_crypto = crypto
		local random_ok, bytes = pcall(random_bytes, 1)
		_random_available = random_ok and bytes ~= nil
	end
	return _crypto ~= nil
end

function FolderLockHasher.hasCrypto()
	return _crypto ~= nil
end

function FolderLockHasher.canGenerateModern()
	return _crypto ~= nil and _random_available
end

function FolderLockHasher.hash(password)
	if FolderLockHasher.canGenerateModern() then
		return new_verifier(password)
	end
	return djb2_hash(password)
end

function FolderLockHasher.verify(password, stored)
	if type(stored) == "table" then
		if not _crypto then
			return nil, "crypto-unavailable"
		end
		return verify_verifier(password, stored)
	end
	if type(stored) ~= "string" or djb2_hash(password) ~= stored then
		return false
	end
	return true
end

return FolderLockHasher
