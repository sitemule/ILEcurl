#!/QOpenSys/pkgs/bin/bash
# Test how ic_curl hands the url and the curl options over to curl: a small server on this
# machine answers with the request as it arrived, and that is compared with what was meant.
# Run on the IBM i from the project folder, after the service program is built:
#    test/arguments.sh [LIB]          LIB: the library with ILECURL (default ILECURL)
# Prints PASS / FAIL for each check. Exit code = failed checks.
export PATH=/QOpenSys/pkgs/bin:/QOpenSys/usr/bin:/usr/bin:.
LIB=${1:-ILECURL}
cd "$(dirname "$0")/.." || exit 1
DIR=$(mktemp -d /tmp/ilecurl-test.XXXXXX)
FAILED=0
trap 'kill $SRV 2>/dev/null; rm -rf "$DIR"' EXIT

cat > $DIR/echo.py <<'PY'
import socket, sys
s = socket.socket(); s.bind(('127.0.0.1', 0)); s.listen(5)
open(sys.argv[1] + '/port', 'w').write(str(s.getsockname()[1]))
while True:
    c, _ = s.accept(); c.settimeout(10); d = b''
    try:
        while b'\r\n\r\n' not in d:
            b = c.recv(65536)
            if not b: break
            d += b
        head, _, body = d.partition(b'\r\n\r\n')
        n = [int(l.split(b':')[1]) for l in head.split(b'\r\n') if l.lower().startswith(b'content-length:')]
        while n and len(body) < n[0]:
            b = c.recv(65536)
            if not b: break
            body += b
        d = b'ECHO\n' + head.replace(b'\r', b'') + b'\nBODY=' + body + b'\n'
        c.sendall(b'HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: %d\r\n\r\n' % len(d) + d)
    except Exception as e:
        sys.stderr.write('%r\n' % e)
    c.close()
PY
python3 $DIR/echo.py $DIR </dev/null 2>$DIR/echo.log & SRV=$!
for i in 1 2 3 4 5 6 7 8 9 10; do [ -s $DIR/port ] && break; sleep 1; done
[ -s $DIR/port ] || { echo "FAIL the echo server did not start"; cat $DIR/echo.log; exit 1; }
URL=http://127.0.0.1:$(cat $DIR/port)

gmake -s ts04Args.rpgle DIR=test BIN_LIB=$LIB >$DIR/compile.log 2>&1
system "CHKOBJ OBJ($LIB/TS04ARGS) OBJTYPE(*PGM)" >/dev/null 2>&1 || { echo "FAIL compile ts04Args"; cat $DIR/compile.log; exit 1; }

# run <url> <parms>: the answer in $DIR/result.txt
run() {
	rm -f $DIR/result.txt
	printf '%s' "$1" > $DIR/url.txt; printf '%s' "$2" > $DIR/parms.txt
	setccsid 1208 $DIR/url.txt $DIR/parms.txt
	qsh -c "liblist -a $LIB; system \"CALL PGM($LIB/TS04ARGS) PARM('$DIR')\"" </dev/null >$DIR/call.log 2>&1
}
# check <text> <url> <parms> <line expected in the request>...
check() {
	local text=$1 url=$2 parms=$3 want; shift 3
	run "$url" "$parms"
	for want in "$@"; do
		grep -qaxF -- "$want" $DIR/result.txt 2>/dev/null && continue
		echo "FAIL $text - expected: ${want:0:200}"; FAILED=$((FAILED+1))
		head -c 600 $DIR/result.txt 2>/dev/null; cat $DIR/call.log; return
	done
	echo "PASS $text"
}

check "a plain url"                      "$URL/a?b=1&c=2"          ''                       'GET /a?b=1&c=2 HTTP/1.1'
check "a dollar sign in the url"         "$URL/a?\$filter=x"       ''                       'GET /a?$filter=x HTTP/1.1'
check "a dollar sign with a backslash"   "$URL/a?\\\$filter=x"     ''                       'GET /a?$filter=x HTTP/1.1'
check "a single quote in the url"        "$URL/a?b='c'"            ''                       "GET /a?b='c' HTTP/1.1"
check "a semicolon in the url"           "$URL/a;b?c=(d)"          ''                       'GET /a;b?c=(d) HTTP/1.1'
check "options in double quotes"         "$URL/a"  '-X PUT -H "X-Test: a  b"'               'PUT /a HTTP/1.1' 'X-Test: a  b'
check "options in single quotes"         "$URL/a"  "-H 'X-Test: say \"hi\"' -H 'X-Two: 2'"  'X-Test: say "hi"' 'X-Two: 2'
check "escaped quotes"                   "$URL/a"  '-d "{\"a\":\"b c\"}"'                   'POST /a HTTP/1.1' 'BODY={"a":"b c"}'
check "quotes inside a word"             "$URL/a"  "-H X-Test:' a b'\"c'd\""                "X-Test: a bc'd"
check "a backslash outside quotes"       "$URL/a"  '-H X-Test:\ a\ b'                       'X-Test: a b'
check "blanks and line breaks"           "$URL/a"  "  -H   'X-Test: 1'
	-H 'X-Two: 2'  "                                                                     'X-Test: 1' 'X-Two: 2'
check "an empty argument"                "$URL/a"  "-d '' -H 'X-Test: 1'"                   'POST /a HTTP/1.1' 'X-Test: 1' 'BODY='
check "special characters in an option"  "$URL/a"  "-H 'X-Test: \$HOME;|&<>*~#'"            'X-Test: $HOME;|&<>*~#'
long=$(head -c 30000 /dev/zero | tr '\0' 'x')
check "a url of 30000 characters"        "$URL/$long"              ''                       "GET /$long HTTP/1.1"
head -c 4000 /dev/zero | tr '\0' "'" > $DIR/q; quotes=$(cat $DIR/q)
check "4000 single quotes"               "$URL/$quotes"            ''                       "GET /$quotes HTTP/1.1"

echo "$FAILED failed"
exit $FAILED
