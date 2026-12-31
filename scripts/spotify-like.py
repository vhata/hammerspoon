"""Authorize explicitly or save one captured track without prompting.

Exit codes for spotify.lua: 0 saved, 2 failed/invalid, 3 login needed,
4 dependency missing. Never print credentials or exception messages.
"""

import logging
from pathlib import Path
import re
import secrets
import sys

SCOPE = "user-library-modify"
REDIRECT = "http://127.0.0.1:8765/callback"
CACHE = Path.home() / ".local/state/hammerspoon/spotify.json"


def usable(token):
    return (
        isinstance(token, dict)
        and all(isinstance(token.get(key), str) and token[key].strip()
                for key in ("access_token", "refresh_token", "scope"))
        and SCOPE in token["scope"].split()
        and type(token.get("expires_at")) is int
    )


def access_token(spotipy, login):
    """Use a single private file for the public client ID and its tokens."""
    disk = spotipy.CacheFileHandler(cache_path=str(CACHE))
    if login:
        client_id = input("Spotify app Client ID (public, not the secret): ").strip()
        if not re.fullmatch(r"[A-Za-z0-9]+", client_id):
            return None
        CACHE.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        cached = None
    else:
        cached = disk.get_cached_token()
        if not usable(cached):
            return None
        client_id = cached.get("client_id")
        if not isinstance(client_id, str) or not client_id.strip():
            return None

    memory = spotipy.MemoryCacheHandler()
    oauth = spotipy.SpotifyPKCE(
        client_id=client_id, redirect_uri=REDIRECT, scope=SCOPE,
        state=secrets.token_urlsafe(32), cache_handler=memory,
        open_browser=login, requests_timeout=8,
    )
    if login:
        oauth.get_access_token(check_cache=False)
        token = memory.get_cached_token()
    else:
        # get_access_token can prompt even with open_browser=False.
        # validate_token only checks the cache and refreshes expired tokens.
        token = oauth.validate_token(cached)

        if token is not None:
            # A refresh response can omit an unchanged scope.
            token.setdefault("scope", cached["scope"])

    if not usable(token):
        return None
    if token != cached:
        # A refresh can rotate the token. Persist it before using it, and
        # check for write failures that Spotipy only reports through logs.
        record = dict(token, client_id=client_id)
        disk.save_token_to_cache(record)
        if disk.get_cached_token() != record:
            raise OSError("Could not save Spotify authorization")
    return token["access_token"]


def main(argv):
    login = argv == ["--login"]
    if not login and (len(argv) != 1 or not re.fullmatch(r"spotify:track:[A-Za-z0-9]{22}", argv[0])):
        return 2

    # Third-party log messages can contain server responses and URLs.
    logging.disable(logging.CRITICAL)
    try:
        import spotipy
    except ImportError:
        return 4

    try:
        token = access_token(spotipy, login)
        if not token:
            return 3
        if not login:
            api = spotipy.Spotify(auth=token, requests_timeout=8, retries=0, status_retries=0)
            api.current_user_saved_tracks_add([argv[0]])
    except spotipy.SpotifyOauthError:
        return 3
    except spotipy.SpotifyException as error:
        return 3 if error.http_status in (401, 403) else 2
    except Exception:
        return 2
    return 0


if __name__ == "__main__":
    status = main(sys.argv[1:])
    if sys.argv[1:] == ["--login"]:
        print({
            0: "Spotify authorization saved.",
            2: "Could not complete login. Check the callback port, connection and cache permissions.",
            3: "Authorization failed. Check the app ID, redirect URI and library permission.",
            4: "Install Spotipy first (see README → Spotify likes).",
        }[status])
    sys.exit(status)
