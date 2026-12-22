#!/usr/bin/env bash
# Downloads pinned tools into .tools and checks them against the publishers' checksums.
# Nothing is installed on the system.
source "$(dirname "$0")/lib.sh"

KIND=v0.33.0 KUBECTL=v1.37.0 HELM=v3.22.2 TERRAFORM=1.17.3
case "$(uname -m)" in
  x86_64) ARCH=amd64 ;;
  aarch64 | arm64) ARCH=arm64 ;;
  *) fail "Unsupported processor: $(uname -m)" ;;
esac
[ "$(uname -s)" = Linux ] || fail "Run this on Linux or inside WSL."
command -v unzip >/dev/null || fail "Install unzip first: sudo apt install -y unzip"

mkdir -p .tools
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fetch() { curl -fsSL --retry 3 -o "$work/$1" "$2"; }
check() { echo "$2  $work/$1" | sha256sum --check --quiet || fail "Checksum mismatch: $1"; }
have() { [ "$(cat ".tools/$1.version" 2>/dev/null)" = "$2" ] && [ -x ".tools/$1" ]; }
keep() { install -m 755 "$work/$1" ".tools/$2"; echo "$3" > ".tools/$2.version"; echo "$2 $3"; }

if ! have kind $KIND; then
  url=https://github.com/kubernetes-sigs/kind/releases/download/$KIND/kind-linux-$ARCH
  fetch kind "$url"; fetch kind.sum "$url.sha256sum"
  check kind "$(cut -d' ' -f1 "$work/kind.sum")"; keep kind kind $KIND
fi
if ! have kubectl $KUBECTL; then
  url=https://dl.k8s.io/release/$KUBECTL/bin/linux/$ARCH/kubectl
  fetch kubectl "$url"; fetch kubectl.sum "$url.sha256"
  check kubectl "$(cat "$work/kubectl.sum")"; keep kubectl kubectl $KUBECTL
fi
if ! have helm $HELM; then
  url=https://get.helm.sh/helm-$HELM-linux-$ARCH.tar.gz
  fetch helm.tgz "$url"; fetch helm.sum "$url.sha256sum"
  check helm.tgz "$(cut -d' ' -f1 "$work/helm.sum")"
  tar -xzf "$work/helm.tgz" -C "$work" --strip-components=1 "linux-$ARCH/helm"; keep helm helm $HELM
fi
if ! have terraform $TERRAFORM; then
  url=https://releases.hashicorp.com/terraform/$TERRAFORM
  file=terraform_${TERRAFORM}_linux_$ARCH.zip
  fetch tf.zip "$url/$file"; fetch tf.sum "$url/terraform_${TERRAFORM}_SHA256SUMS"
  check tf.zip "$(awk -v f="$file" '$2 == f {print $1}' "$work/tf.sum")"
  unzip -qo "$work/tf.zip" terraform -d "$work"; keep terraform terraform $TERRAFORM
fi
echo "Tools are ready."
