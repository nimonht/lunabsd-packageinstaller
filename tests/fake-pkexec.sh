#!/bin/sh
# A stand-in for pkexec (host runs): runs the command as the same user, no
# password. FAKE_PKEXEC=cancel|deny|noagent makes it fail the way pkexec does.
case "${FAKE_PKEXEC:-}" in
cancel) exit 126 ;;
deny)
	echo "Error executing command as another user: Not authorized" >&2
	exit 127
	;;
noagent)
	echo "Error executing command as another user: No authentication agent found." >&2
	exit 127
	;;
esac
exec "$@"
