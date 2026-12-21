local helpers = dofile("tests/_helpers.lua")
local t = helpers.runner()
local eq = helpers.eq

local function hex(value)
	return (value:gsub(".", function(byte)
		return string.format("%02x", byte:byte())
	end))
end

package.path = "./folderlock.koplugin/?.lua;" .. package.path

local function load_hasher(crypto)
	helpers.install_stubs()
	package.loaded["ffi/crypto"] = crypto
	package.loaded["util/folderlock_hasher"] = nil
	return require("util/folderlock_hasher")
end

local function unavailable_crypto()
	package.loaded["ffi/crypto"] = nil
	package.preload["ffi/crypto"] = function()
		error("crypto unavailable")
	end
	return load_hasher()
end

local function fake_crypto()
	return {
		pbkdf2_hmac_sha1 = function(password, salt, iterations, key_length)
			local seed = password .. salt .. tostring(iterations)
			local result = ""
			while #result < key_length do
				result = result .. seed
			end
			return result:sub(1, key_length)
		end,
	}
end

t.test("falls back to legacy DJB2 when KOReader crypto is unavailable", function()
	local hasher = unavailable_crypto()
	eq(hasher.initialize(), false)
	eq(hasher.hash(""), "5381")
	eq(hasher.hash("test"), "2090570867")
	eq(hasher.verify("secret", hasher.hash("secret")), true)
	eq(hasher.verify("wrong", hasher.hash("secret")), false)
end)

t.test("uses salted PBKDF2 when KOReader crypto and secure random are available", function()
	local original_open = io.open
	local random_byte = 0
	io.open = function(path, mode)
		if path == "/dev/urandom" and mode == "rb" then
			random_byte = random_byte + 1
			local bytes = string.rep(string.char(random_byte), 32)
			return {
				read = function(_, length) return bytes:sub(1, length) end,
				close = function() return true end,
			}
		end
		return original_open(path, mode)
	end
	local hasher = load_hasher(fake_crypto())
	local initialized = hasher.initialize()
	local verifier = hasher.hash("secret")
	local another = hasher.hash("secret")
	io.open = original_open
	eq(initialized, true)
	eq(hasher.canGenerateModern(), true)
	eq(verifier.algorithm, "pbkdf2-hmac-sha1")
	eq(verifier.iterations, 75000)
	eq(#verifier.salt, 32)
	eq(#verifier.digest, 64)
	eq(verifier.salt == another.salt, false)
	eq(hasher.verify("secret", verifier), true)
	eq(hasher.verify("wrong", verifier), false)
	local malformed = {
		algorithm = verifier.algorithm,
		iterations = 1,
		salt = verifier.salt,
		digest = verifier.digest,
	}
	eq(hasher.verify("secret", malformed), false)
	local old_iterations = 50000
	local old_salt = string.rep("s", 16)
	local old_digest = fake_crypto().pbkdf2_hmac_sha1("secret", old_salt, old_iterations, 32)
	eq(hasher.verify("secret", {
		algorithm = "pbkdf2-hmac-sha1",
		iterations = old_iterations,
		salt = hex(old_salt),
		digest = hex(old_digest),
	}), true)
	-- Legacy entries remain verifiable after crypto becomes available.
	eq(hasher.verify("test", "2090570867"), true)
end)

t.test("does not downgrade modern entries when crypto is unavailable", function()
	local hasher = unavailable_crypto()
	eq(hasher.initialize(), false)
	eq(hasher.verify("secret", {
		algorithm = "pbkdf2-hmac-sha1",
		iterations = 75000,
		salt = "00112233445566778899aabbccddeeff",
		digest = string.rep("00", 32),
	}), nil)
end)

t.test("uses legacy hashes if crypto exists but /dev/urandom is unavailable", function()
	local original_open = io.open
	local random_byte = 1
	io.open = function(path, mode)
		if path == "/dev/urandom" and mode == "rb" then
			local bytes = string.rep(string.char(random_byte), 32)
			return {
				read = function(_, length) return bytes:sub(1, length) end,
				close = function() return true end,
			}
		end
		return original_open(path, mode)
	end
	local hasher = load_hasher(fake_crypto())
	hasher.initialize()
	local modern = hasher.hash("secret")
	io.open = function(path, mode)
		if path == "/dev/urandom" and mode == "rb" then
			return nil, "unavailable"
		end
		return original_open(path, mode)
	end
	local initialized = hasher.initialize()
	local can_generate = hasher.canGenerateModern()
	local legacy = hasher.hash("secret")
	local modern_still_verifies = hasher.verify("secret", modern)
	io.open = original_open
	eq(initialized, true)
	eq(hasher.hasCrypto(), true)
	eq(can_generate, false)
	eq(type(legacy), "string")
	eq(hasher.verify("secret", legacy), true)
	eq(modern_still_verifies, true)
end)

t.test("normalize_path handles nil, empty, resolved and fallback", function()
	local hasher = load_hasher()
	eq(hasher.normalize(nil), nil)
	eq(hasher.normalize(""), nil)
	eq(hasher.normalize("/books"), "/books")
	eq(hasher.normalize("/unknown"), "/unknown")
end)

package.preload["ffi/crypto"] = nil

t.done()
