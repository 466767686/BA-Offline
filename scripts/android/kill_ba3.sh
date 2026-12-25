for p in /proc/[0-9]*; do
  n=$(cat $p/comm 2>/dev/null)
  case "$n" in
    *BlueArchive*) echo "KILL ${p##*/} $n"; kill -9 "${p##*/}" 2>/dev/null;;
  esac
done
