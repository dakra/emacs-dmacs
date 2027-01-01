# Installing emacs-dmacs

## macOS

```sh
brew install dakra/tap/emacs-dmacs
```

This builds Emacs, which takes about ten minutes.  Another Emacs from
Homebrew has to be unlinked first, for example with `brew unlink emacs`.
To have the apps in Finder and Spotlight, and to start Emacs as a daemon at
login:

```sh
ln -s "$(brew --prefix emacs-dmacs)"/Emacs*.app /Applications
brew services start emacs-dmacs
```

To build it by hand, here with the libraries from Homebrew:

```sh
git clone --depth 1 -b dmacs https://github.com/dakra/emacs-dmacs.git
cd emacs-dmacs
brew install --only-dependencies dakra/tap/emacs-dmacs
./autogen.sh
./configure --with-ns
make
make install    # creates nextstep/Emacs.app
```

## GNU/Linux

Install Git and what your distribution needs to build its own Emacs.  On
Debian and Ubuntu:

```sh
sudo sed -i 's/^Types: deb$/Types: deb deb-src/' /etc/apt/sources.list.d/*.sources
sudo apt update
sudo apt install git
sudo apt build-dep emacs
```

On Fedora:

```sh
sudo dnf install git 'dnf-command(builddep)'
sudo dnf builddep emacs
```

Then build and install it:

```sh
git clone --depth 1 -b dmacs https://github.com/dakra/emacs-dmacs.git
cd emacs-dmacs
./autogen.sh
./configure --with-gpu --with-pgtk    # Wayland
make -j$(nproc)
sudo make install
```

For X11, use `--with-x-toolkit=gtk3` instead of `--with-pgtk`; on Debian and Ubuntu
that also needs the package `libxcb-present-dev`.

The GPU backend needs EGL 1.5 and OpenGL ES 3, with PGTK also
`wayland-egl` and `wayland-client`, and on X11 `xcb`, `xcb-present`, `xext` and an
EGL driver that offers `EGL_EXT_platform_xcb`.  With `--with-gpu`, `configure`
stops with an error if a library is missing.  Without that option it only prints
a warning and leaves the backend out, and `--without-gpu` always does so.

`M-x gpu-status` shows whether Emacs uses the GPU, and the manual [what to do
if not](https://dakra.github.io/emacs-dmacs/gpu/Troubleshooting.html).

PCRE regexps need PCRE2 10.36 or later, in the package `libpcre2-dev` or
`pcre2-devel`.  `configure` prints a warning if it is missing.

Playing videos needs `libmpv.so.2`, at run time only.  Some systems have
it in the package of mpv, others in one of its own, such as `libmpv2`.

## Nix

The repository is a flake for GNU/Linux.  To try it:

```sh
nix run github:dakra/emacs-dmacs
```

To install it on NixOS, add it to the inputs of your flake:

```nix
dmacs = {
  url = "github:dakra/emacs-dmacs";
  inputs.nixpkgs.follows = "nixpkgs";
};
```

and the package to `environment.systemPackages`:

```nix
inputs.dmacs.packages.${pkgs.stdenv.hostPlatform.system}.default
```

The default package is for Wayland, `emacs-gtk3` is for X11.  With
`default.pkgs.withPackages (epkgs: [ epkgs.magit ])` Emacs comes with
packages from nixpkgs.  Nix builds Emacs on your machine.

To stay on a release, add its tag to the address:
`github:dakra/emacs-dmacs/TAG`.

On other distributions, programs from Nix do not find the driver of the GPU,
and Emacs uses the stock renderer.  [Home Manager](https://nix-community.github.io/home-manager/usage/gpu-non-nixos.html) can set that up.

## Updating a clone

The branch `dmacs` is rebased onto GNU Emacs `master` from time to time, so
`git pull` does not work.  Use this instead:

```sh
git fetch --depth 1 origin dmacs
git reset --hard FETCH_HEAD
```

Then build and install it again.  To stay on a release, check out its tag.
