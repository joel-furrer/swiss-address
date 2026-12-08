{ pkgs }:
let
  vendor = pkgs.rustPlatform.importCargoLock { lockFile = ../Cargo.lock; };
in
pkgs.runCommand "swiss-address-third-party-notices.tar.gz" { } ''
  mkdir -p notices/rust
  cp ${pkgs.rustc-unwrapped.doc}/share/doc/rustc/COPYRIGHT-library.html notices/rust/
  cp -r ${pkgs.rustc-unwrapped.doc}/share/doc/rustc/licenses notices/rust/
  destination="$PWD/notices"
  cd ${vendor}
  # Include the upstream texts and bundled C library notices in each locked crate.
  find -L . -type f \( -iname 'licen[sc]e*' -o -iname 'copying*' -o -iname 'notice*' \
    -o -iname 'copyright*' -o -iname 'third*party*notice*' -o -path './*/Cargo.toml' \) \
    -exec sh -c 'destination=$1; shift; for file do install -Dm644 "$file" "$destination/$file"; done' sh "$destination" {} +
  cd "$destination"
  tar --sort=name --mtime=@1 --owner=0 --group=0 --numeric-owner -cf - . | gzip -n > "$out"
''
