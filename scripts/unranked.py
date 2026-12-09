"""Select an unranked online identity for sessions launched with cheats."""

from hashlib import sha256
import json
from urllib.request import urlopen


PREFIX = "Unranked-"
NAME_KEYS = ("SANCTUARY_ONLINE_NAME", "BB_SHADNET_NPID", "BB_USER_NAME")


def online_identity_overrides(env, selected_patches):
    if env.get("SANCTUARY_ONLINE", env.get("BB_ONLINE")) != "1":
        return {}
    name = env.get("BB_SHADNET_NPID") or env.get("SANCTUARY_ONLINE_NAME") or "Player"
    already_unranked = name.lower().startswith(PREFIX.lower())
    if not already_unranked and not any(
        patch.startswith(("Cheat: ", "D3T ")) for patch in selected_patches
    ):
        return {}

    endpoint = env.get("BB_D3_TITLEAUTH")
    if not endpoint:
        endpoint = f'http://{env.get("SANCTUARY_ONLINE_SERVER", "127.0.0.1")}:31316'
    try:
        with urlopen(endpoint.rstrip("/") + "/healthz", timeout=3) as response:
            health = json.load(response)
        supported = (isinstance(health, dict) and health.get("service") == "d3demonware"
                     and health.get("ready") is True and health.get("unranked_leaderboards") is True)
    except (OSError, ValueError):
        supported = False
    if not supported:
        raise ValueError("Cheat session requires a private server that supports unranked leaderboards.")

    alias = name if already_unranked else PREFIX + sha256(name.lower().encode("utf-8")).hexdigest()[:7]
    return dict.fromkeys(NAME_KEYS, alias)
