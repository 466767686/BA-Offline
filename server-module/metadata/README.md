# Client metadata patch payload

`global-metadata.dat` is the Blue Archive 1.75.479435 IL2CPP metadata with the
gateway RSA public key swapped for the local server key. It is about 36 MB and
is deliberately not committed to git. The release module payloads include it at
`metadata/global-metadata.dat`; `patch_metadata.sh` installs it into the game's
external files path and only when the metadata hash matches the expected
original/patched values for this exact game version.

Why: without this file the client encrypts the gateway handshake with the
official Nexon key. The server returns an empty-data/login failure even though
the network and mitmproxy CA are correct.
