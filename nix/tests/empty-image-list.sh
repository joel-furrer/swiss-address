# A disconnected Docker daemon can return an empty listing on stdout and fail.
listing=$("$1" image ls -q) || exit "$?"
test -z "$listing"
