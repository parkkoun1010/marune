#!/bin/bash
# Scans a folder that is about to be published for sensitive content.
#
#   tools/scan-public.sh <folder> [patterns-file]
#
# HARD findings exit 1: home paths, emails, phone numbers, keys and tokens,
# Apple team IDs, signing files, local data files, and files over 5 MB.
# The optional patterns file holds one extended regex per line (# starts a
# comment). Its matches are SOFT: printed for the owner to decide, exit 0.
# Keep that file outside the repository, since its patterns name what to hide.
set -euo pipefail

dir="${1:?usage: scan-public.sh <folder> [patterns-file]}"
patterns="${2:-}"
[ -d "$dir" ] || { echo "scan-public: no folder $dir" >&2; exit 2; }

hard=0

# Text files only, .git skipped, each hit as path:line: text cut to 200 characters.
search() {
	grep -rInE --exclude-dir=.git -e "$1" "$dir" 2>/dev/null | cut -c1-200 || true
}

report_hard() {
	local rule="$1" pattern="$2" hits
	hits="$(search "$pattern")"
	if [ -n "$hits" ]; then
		hard=1
		printf '%s\n' "$hits" | sed "s|^|HARD $rule |"
	fi
}

report_hard home-path '/Users/[A-Za-z]|/home/[a-z]'

# Emails are HARD except the contact addresses the owner chose to publish, listed one per line in
# tools/public-contacts.txt. A line that still holds any other address after removing those is reported.
email_re='[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+\.[A-Za-z0-9.-]*[A-Za-z]{2,}'
contacts="$(dirname "$0")/public-contacts.txt"
email_hits="$(search "$email_re")"
if [ -n "$email_hits" ] && [ -f "$contacts" ]; then
	while IFS= read -r addr || [ -n "$addr" ]; do
		case "$addr" in '' | '#'*) continue ;; esac
		email_hits="$(printf '%s\n' "$email_hits" | sed "s/$(printf '%s' "$addr" | sed 's/[.[\*^$/]/\\&/g')/<published-contact>/g")"
	done < "$contacts"
	email_hits="$(printf '%s\n' "$email_hits" | grep -E "$email_re" || true)"
fi
if [ -n "$email_hits" ]; then
	hard=1
	printf '%s\n' "$email_hits" | sed 's|^|HARD email |'
fi
report_hard phone '(\+82[ -]?1[0-9]|01[016789]-[0-9]{3,4}-[0-9]{4})'
secret_re='((^|[^A-Za-z0-9_-])sk-[A-Za-z0-9_-]{20,}|AIza[0-9A-Za-z_-]{30,}|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{20,}|xox[abprs]-|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----)'
# Firebase's restricted browser key is public. Allow only its verified declaration in this app's SDK config.
firebase_config_line='13f72979eb40d810b09063663ff2e47a8fa2b429f1db12ca71d212eaee8de917'
secret_hits="$(grep -rInE --exclude-dir=.git -e "$secret_re" "$dir" 2>/dev/null || true)"
while IFS=: read -r path line_number line; do
	[ -n "$path" ] || continue
	if [ "$path" = "${dir%/}/app/account-config.js" ] || [ "$path" = "${dir%/}/web/app/account-config.js" ]; then
		digest="$(printf '%s' "$line" | shasum -a 256)"
		[ "${digest%% *}" = "$firebase_config_line" ] && continue
	fi
	hard=1
	printf 'HARD secret %s:%s\n' "$path" "$line_number"
done <<< "$secret_hits"
report_hard apple-team 'DEVELOPMENT_TEAM *= *[A-Z0-9]{10}'

files="$(find "$dir" -path '*/.git' -prune -o \( \
	-name '*.p12' -o -name '*.mobileprovision' -o -name '*.cer' -o -name '.env' -o -name '.env.*' \
	-o -name '*.xcuserstate' -o -name 'xcuserdata' -o -name '*.store' -o -name '*.sqlite' \
	-o -name '*.marunebackup' -o -name '*.xcresult' -o -name '.DS_Store' -o -name '._*' -o -size +5M \
	\) -print 2>/dev/null || true)"
if [ -n "$files" ]; then
	hard=1
	printf '%s\n' "$files" | sed 's|^|HARD file |'
fi

if [ -n "$patterns" ]; then
	[ -f "$patterns" ] || { echo "scan-public: no patterns file $patterns" >&2; exit 2; }
	while IFS= read -r pattern || [ -n "$pattern" ]; do
		case "$pattern" in '' | '#'*) continue ;; esac
		hits="$(search "$pattern")"
		[ -n "$hits" ] || continue
		lines="$(printf '%s\n' "$hits" | wc -l | tr -d ' ')"
		nfiles="$(printf '%s\n' "$hits" | cut -d: -f1 | sort -u | wc -l | tr -d ' ')"
		echo "SOFT /$pattern/ $lines lines in $nfiles files"
		printf '%s\n' "$hits" | head -5 | sed 's|^|  |'
	done < "$patterns"
fi

if [ "$hard" -ne 0 ]; then
	echo "scan-public: HARD findings in $dir" >&2
	exit 1
fi
echo "scan-public: no HARD findings in $dir"
