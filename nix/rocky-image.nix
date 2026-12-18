{ fetchurl }:
{
  image = fetchurl {
    url = "https://dl.rockylinux.org/pub/rocky/9.9/images/x86_64/Rocky-9-Container-Minimal-9.9-20261112.0.x86_64.oci.tar.xz";
    hash = "sha256-4hLHL0R+3bWf3kHUusb+ZjwAyMEFfN/b0yPkWeBnuNs=";
  };
  layer = "blobs/sha256/04a01148be4bd0bee640cac87973c41139f3afe02d36279855989bb071e0324a";
}
