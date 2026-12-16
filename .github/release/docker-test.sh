#!/bin/bash
# The server's image as a user runs it, for gnustep-release-actions'
# docker.yml (given the target and the image built and loaded):
#
# - the tests' model compiled by the image's own momc;
# - started with no model: closed to everyone until it is told who
#   manages it; the admin app served to a browser,
#   the model deployed to two containers by the image's own fcltool, each
#   with notes of its own, kept across a restart;
# - SQLite in its volume, by default: a note made and read back, and kept
#   across a restart;
# - PostgreSQL and MySQL 8 by its settings (FreeCoreData's stores, loaded by
#   name, the password from the environment): a note made and read back;
# - signed in by Keycloak (Tests/keycloak/notes-realm.json): two users, each
#   with rows of their own; a token made for another client refused; the
#   administrator's tenant, used by its group alone; and the device flow,
#   which the apps sign in by, begun.
#
# Its containers, volumes and network are its own, removed at the end.
# Files go in by docker cp, not bind mounts, so that it runs against an
# engine elsewhere too (its ports forwarded here).
#
#   .github/release/docker-test.sh '' freecloudkit-server
set -euo pipefail
image=$2
prefix=fck-image
names="$prefix-files $prefix-many $prefix-sqlite $prefix-postgres $prefix-mysql $prefix-db-postgres $prefix-db-mysql $prefix-oidc $prefix-keycloak"
trap 'docker rm -f $names > /dev/null 2>&1 || true
      docker volume rm $prefix-data $prefix-many $prefix-model > /dev/null 2>&1 || true
      docker network rm $prefix > /dev/null 2>&1 || true' EXIT
docker network create $prefix > /dev/null

fail() {
  echo "FAIL $1"
  [ -z "${2:-}" ] || docker logs "$2" 2>&1 | tail -50
  exit 1
}
up() {
  for _ in $(seq 1 120); do curl -sf -o /dev/null "$1" && return 0; sleep 1; done
  fail "$1 did not answer" "$2"
}
# ask <status wanted> <container> <curl's arguments>: what it answered.
ask() {
  local wanted=$1 container=$2 answer status
  shift 2
  answer=$(curl -s -w '\n%{http_code}' -H 'Content-Type: application/json' "$@")
  status=${answer##*$'\n'}
  [ "$status" = "$wanted" ] || fail "$status, not $wanted: $* -> ${answer%$'\n'*}" "$container" >&2
  printf '%s' "${answer%$'\n'*}"
}
titles() {
  python3 -c 'import json, sys; print(",".join(sorted(n["Title"] for n in json.load(sys.stdin)["value"])))'
}
serve() {
  local name=$1 port=$2
  shift 2
  docker run -d --name "$prefix-$name" --network $prefix -p "127.0.0.1:$port:8080" -v $prefix-model:/model:ro \
    -e FCL_MODEL=/model/Notes.momd -e "FCL_SERVICE_ROOT=http://127.0.0.1:$port/" "$@" "$image" > /dev/null
  up "http://127.0.0.1:$port/health" "$prefix-$name"
}
note() {
  ask 201 "$2" -X POST "http://127.0.0.1:$1/private/Notes" -d '{"FclRecordName":"milk","Title":"Milk 🥛"}' > /dev/null
  [ "$(ask 200 "$2" "http://127.0.0.1:$1/private/Notes" | titles)" = "Milk 🥛" ] || fail "the note is not read back" "$2"
}

docker create --name $prefix-files -v $prefix-model:/model --user 0 --entrypoint /app/momc "$image" \
  /model/Notes.xcdatamodeld /model/Notes.momd > /dev/null
docker cp -q Tests/Notes.xcdatamodeld $prefix-files:/model/
docker start -a $prefix-files || fail "momc did not compile the model"
echo "momc: the model compiled"

# With no model. (No sign-in either: whoever reaches it is let manage it.)
many() {
  docker run -d --name $prefix-many --network $prefix -p 127.0.0.1:18095:8080 -v $prefix-many:/data \
    -e FCL_SERVICE_ROOT=http://127.0.0.1:18095/ -e FCL_ADMINISTRATORS="${1:-*}" "$image" > /dev/null
  up http://127.0.0.1:18095/health $prefix-many
}
root=http://127.0.0.1:18095
# Said nothing of who manages it, it lets no one.
many ' '
ask 403 $prefix-many $root/admin/Containers > /dev/null
docker rm -f $prefix-many > /dev/null
many
[[ "$(curl -sL $root/)" == *Objective-J* ]] || fail "no admin app at the server's address" $prefix-many
for app in Notes Other; do
  docker run --rm --network container:$prefix-many -v $prefix-model:/model:ro --entrypoint /app/fcltool "$image" \
    deploy /model/Notes.momd -Server http://127.0.0.1:8080/ -Container iCloud.org.example.$app || fail "fcltool did not deploy to $app" $prefix-many
done
ask 201 $prefix-many -X POST $root/iCloud.org.example.Notes/private/Notes -d '{"FclRecordName":"milk","Title":"Milk"}' > /dev/null
docker rm -f $prefix-many > /dev/null
many
[ "$(ask 200 $prefix-many $root/iCloud.org.example.Notes/private/Notes | titles)" = "Milk" ] || fail "the container's note is not kept" $prefix-many
[ -z "$(ask 200 $prefix-many $root/iCloud.org.example.Other/private/Notes | titles)" ] || fail "one app's note is in another's container" $prefix-many
echo "Containers: two apps' models deployed, their notes apart and kept; the admin app served"

serve sqlite 18090 -v $prefix-data:/data
note 18090 $prefix-sqlite
docker rm -f $prefix-sqlite > /dev/null
serve sqlite 18090 -v $prefix-data:/data
[ "$(ask 200 $prefix-sqlite http://127.0.0.1:18090/private/Notes | titles)" = "Milk 🥛" ] || fail "the volume's note is not kept" $prefix-sqlite
echo "SQLite: a note kept in the volume across a restart"

docker run -d --name $prefix-db-postgres --network $prefix -e POSTGRES_PASSWORD=test -e POSTGRES_DB=notes postgres:16 > /dev/null
docker run -d --name $prefix-db-mysql --network $prefix -e MYSQL_ROOT_PASSWORD=test -e MYSQL_DATABASE=notes mysql:8 > /dev/null
for _ in $(seq 1 90); do docker exec $prefix-db-postgres pg_isready -h 127.0.0.1 -U postgres > /dev/null 2>&1 && break; sleep 1; done
for _ in $(seq 1 90); do docker exec $prefix-db-mysql mysql -h 127.0.0.1 -uroot -ptest -e 'SELECT 1' > /dev/null 2>&1 && break; sleep 1; done
serve postgres 18091 -e FCL_STORE_KIND=postgresql -e FCL_STORE_LOCATION=postgresql://postgres@$prefix-db-postgres/notes \
  -e FCL_STORE_PASSWORD_ENVIRONMENT=STORE_PASSWORD -e STORE_PASSWORD=test
note 18091 $prefix-postgres
echo "PostgreSQL: a note made and read back"
serve mysql 18092 -e FCL_STORE_KIND=mysql -e FCL_STORE_LOCATION=mysql://root@$prefix-db-mysql/notes \
  -e FCL_STORE_PASSWORD_ENVIRONMENT=STORE_PASSWORD -e STORE_PASSWORD=test
note 18092 $prefix-mysql
echo "MySQL: a note made and read back"

# The realm's address is the same to the server as in its tokens.
anna=11111111-1111-4111-8111-111111111111
issuer=http://$prefix-keycloak:8080/realms/notes
docker create --name $prefix-keycloak --network $prefix -p 127.0.0.1:18093:8080 -e KC_HOSTNAME=http://$prefix-keycloak:8080 \
  quay.io/keycloak/keycloak:26.0 start-dev --import-realm > /dev/null
docker cp -q Tests/keycloak $prefix-keycloak:/opt/keycloak/data/import
docker start $prefix-keycloak > /dev/null
up http://127.0.0.1:18093/realms/notes/.well-known/openid-configuration $prefix-keycloak
serve oidc 18094 -e FCL_JWT_ISSUER=$issuer -e FCL_JWT_AUDIENCE=notes -e FCL_ADMINISTRATORS=$anna
token() {
  curl -s "http://127.0.0.1:18093/realms/notes/protocol/openid-connect/token" -d grant_type=password -d scope=openid \
    -d "client_id=$2" -d "username=$1" -d password=test \
    | python3 -c 'import json, sys; a = json.load(sys.stdin); print(a.get("access_token") or sys.exit("no token: %s" % a))'
}
as_anna="Authorization: Bearer $(token anna notes)"
as_ben="Authorization: Bearer $(token ben notes)"
root=http://127.0.0.1:18094
ask 401 $prefix-oidc $root/private/Notes > /dev/null
ask 401 $prefix-oidc $root/private/Notes -H "Authorization: Bearer $(token anna another-app)" > /dev/null
ask 201 $prefix-oidc $root/private/Notes -H "$as_anna" -X POST -d '{"FclRecordName":"hers","Title":"Anna'"'"'s"}' > /dev/null
[ "$(ask 200 $prefix-oidc $root/private/Notes -H "$as_anna" | titles)" = "Anna's" ] || fail "Anna does not read her note" $prefix-oidc
[ -z "$(ask 200 $prefix-oidc $root/private/Notes -H "$as_ben" | titles)" ] || fail "Ben reads Anna's note" $prefix-oidc
echo "Keycloak: each user their own rows; another client's token refused"
ask 403 $prefix-oidc $root/admin/Tenants -H "$as_ben" -X POST -d '{"Name":"bens","Group":"staff"}' > /dev/null
ask 201 $prefix-oidc $root/admin/Tenants -H "$as_anna" -X POST -d '{"Name":"acme","Group":"staff"}' > /dev/null
# (Who manages something may ask; a tenant is shown to an administrator.)
seen() { python3 -c 'import json, sys; print(",".join(t["Name"] for t in json.load(sys.stdin)["value"]))'; }
[ "$(ask 200 $prefix-oidc $root/admin/Tenants -H "$as_anna" | seen)" = acme ] || fail "Anna does not see her tenant" $prefix-oidc
[ -z "$(ask 200 $prefix-oidc $root/admin/Tenants -H "$as_ben" | seen)" ] || fail "Ben sees the tenants" $prefix-oidc
ask 200 $prefix-oidc $root/acme/private/Notes -H "$as_anna" > /dev/null
ask 403 $prefix-oidc $root/acme/private/Notes -H "$as_ben" > /dev/null
echo "Keycloak: the administrator's tenant, its group's alone"
# How a device learns where to sign in, and the code it is given there.
metadata=$(ask 200 $prefix-oidc "$root/private/\$metadata")
[[ "$metadata" == *"$issuer"* ]] || fail "\$metadata does not name the issuer" $prefix-oidc
curl -s "http://127.0.0.1:18093/realms/notes/protocol/openid-connect/auth/device" -d client_id=notes -d "scope=openid profile offline_access" \
  | python3 -c 'import json, sys; a = json.load(sys.stdin); sys.exit(0 if a.get("user_code") else "no code: %s" % a)' \
  || fail "the device flow does not begin" $prefix-keycloak
echo "Keycloak: the device flow begun"
