# PkgHive RPM packaging
#   pkghive-core              the node: shares and fetches cached RPMs on the LAN
#   pkghive-plugin-vault      optional archive of older package versions (needs core)
#   pkghive-plugin-dashboard  optional web UI (needs core)
# Meta packages:
#   pkghive-server = core + vault        pkghive-dashboard = core + dashboard
#   pkghive-full   = server + dashboard
#
# Build with `rpmbuild -ba` (not mock): the dashboard release needs network access for Hex
# packages. Build without the dashboard:  rpmbuild --without dashboard ...
%bcond_without dashboard

# The dashboard is an Elixir release without a bundled Erlang: it uses the system one
# (it Requires the Erlang pieces it uses, not the whole `erlang` metapackage: that one pulls in the wx GUI toolkit,
# GTK, audio libraries and so on, about 450 packages), so everything here is architecture independent.
%global debug_package %{nil}

Name:           pkghive
Version:        0.1.0
Release:        0.1%{?snap:.%{snap}}%{?dist}
Summary:        Share cached RPM packages between Fedora machines on a LAN
License:        Apache-2.0
URL:            https://github.com/austinwklein/PkgHive
BuildArch:      noarch
Source0:        %{name}-%{version}.tar.gz

BuildRequires:  systemd-rpm-macros
%if %{with dashboard}
BuildRequires:  elixir
BuildRequires:  erlang-erts
BuildRequires:  erlang-compiler
BuildRequires:  git-core
%endif

%description
PkgHive finds other PkgHive nodes with mDNS, takes the expected SHA-256 of each
package from the real repository metadata, copies packages from a peer that holds
that exact file and falls back to the mirror otherwise.

# ---------------------------------------------------------------- core
%package -n pkghive-core
Summary:        PkgHive node: share and reuse cached RPMs on the LAN
BuildArch:      noarch
Requires:       python3 >= 3.11
Requires:       python3-zeroconf
Requires:       python3-cryptography
Requires:       python3-textual
Requires:       zchunk
Requires:       rpm
Requires:       openssl
Requires(post): openssl
Recommends:     firewalld
%{?systemd_requires}

%description -n pkghive-core
The PkgHive node service and the `pkghive` command (serve, search, upgrade,
settings, prune). Installing it makes dnf keep downloaded packages, which is what
other nodes copy from you.

# ---------------------------------------------------------------- vault
%package -n pkghive-plugin-vault
Summary:        PkgHive Vault: keep older package versions for the whole hive
BuildArch:      noarch
Requires:       pkghive-core = %{version}-%{release}

%description -n pkghive-plugin-vault
Archives verified packages from peers, several versions back, tagged by release,
architecture and repository. Meant for an always-on server. Enable it in
/etc/pkghive/config.toml ([vault] enabled = true) or install pkghive-server.

# ---------------------------------------------------------------- dashboard
%if %{with dashboard}
%package -n pkghive-plugin-dashboard
Summary:        PkgHive dashboard: web UI for the hive
Requires:       pkghive-core = %{version}-%{release}
# The OTP applications the release needs at run time (kernel, stdlib, compiler for Elixir itself; crypto, ssl,
# public_key, asn1 for TLS; inets for the HTTP client; runtime_tools and sasl that releases start with).
# If a release ever fails to boot with "application X not found", add erlang-X here.
Requires:       erlang-erts
Requires:       erlang-kernel
Requires:       erlang-stdlib
Requires:       erlang-compiler
Requires:       erlang-crypto
Requires:       erlang-ssl
Requires:       erlang-public_key
Requires:       erlang-asn1
Requires:       erlang-inets
Requires:       erlang-runtime_tools
Requires:       erlang-sasl
Requires(post): openssl
%{?systemd_requires}

%description -n pkghive-plugin-dashboard
Phoenix LiveView web interface. It reads the hive from a core node
(PKGHIVE_CORE_URL in /etc/pkghive/dashboard.env, default this machine).
%endif

# ---------------------------------------------------------------- meta packages
%package -n pkghive-server
Summary:        PkgHive node with the Vault archive enabled
BuildArch:      noarch
Requires:       pkghive-core = %{version}-%{release}
Requires:       pkghive-plugin-vault = %{version}-%{release}

%description -n pkghive-server
Core plus the Vault plugin, switched on for the node service.

%if %{with dashboard}
%package -n pkghive-dashboard
Summary:        PkgHive node with the web dashboard
Requires:       pkghive-core = %{version}-%{release}
Requires:       pkghive-plugin-dashboard = %{version}-%{release}

%description -n pkghive-dashboard
Core plus the dashboard, in one install.

%package -n pkghive-full
Summary:        PkgHive node with Vault and dashboard
Requires:       pkghive-server = %{version}-%{release}
Requires:       pkghive-dashboard = %{version}-%{release}

%description -n pkghive-full
Core, Vault and dashboard.
%endif

# ---------------------------------------------------------------- build
%prep
%autosetup -n %{name}-%{version}

%build
%if %{with dashboard}
cd dashboard/web
export MIX_ENV=prod LANG=C.UTF-8 LC_ALL=C.UTF-8
export HEX_HOME=%{_builddir}/.hex MIX_HOME=%{_builddir}/.mix
mix local.hex --force
mix local.rebar --force
mix deps.get --only prod
mix release pkghive_dashboard --path %{_builddir}/dashboard-release --overwrite
%endif

%install
install -d %{buildroot}%{_bindir} %{buildroot}%{_datadir}/pkghive
install -m 0755 src/pkghive %{buildroot}%{_bindir}/pkghive
for f in access cache config control identity node_info node_search node_server plugins prune stats tls tui upgrade warm; do
    install -m 0644 src/pkghive_$f.py %{buildroot}%{_datadir}/pkghive/
done
install -m 0644 src/pkghive_vault.py %{buildroot}%{_datadir}/pkghive/

install -D -m 0644 packaging/pkghive-node.service %{buildroot}%{_unitdir}/pkghive-node.service
install -D -m 0644 packaging/pkghive.xml %{buildroot}%{_prefix}/lib/firewalld/services/pkghive.xml
install -D -m 0644 packaging/20-pkghive.conf %{buildroot}%{_sysconfdir}/dnf/libdnf5.conf.d/20-pkghive.conf
install -D -m 0644 packaging/config.toml %{buildroot}%{_sysconfdir}/pkghive/config.toml
install -D -m 0644 packaging/vault-enable.conf \
    %{buildroot}%{_unitdir}/pkghive-node.service.d/10-vault.conf
install -d %{buildroot}%{_sharedstatedir}/pkghive
install -d %{buildroot}%{_docdir}/pkghive-server

%if %{with dashboard}
install -d %{buildroot}%{_prefix}/lib
cp -a %{_builddir}/dashboard-release %{buildroot}%{_prefix}/lib/pkghive-dashboard
install -D -m 0644 packaging/pkghive-dashboard.service %{buildroot}%{_unitdir}/pkghive-dashboard.service
install -D -m 0640 packaging/dashboard.env %{buildroot}%{_sysconfdir}/pkghive/dashboard.env
install -d %{buildroot}%{_docdir}/pkghive-dashboard %{buildroot}%{_docdir}/pkghive-full
%endif

# ---------------------------------------------------------------- scriptlets
%post -n pkghive-core
# One control token per machine, kept across upgrades
if [ ! -s %{_sysconfdir}/pkghive/control-token ]; then
    (umask 077; openssl rand -hex 32 > %{_sysconfdir}/pkghive/control-token)
fi
%systemd_post pkghive-node.service

%preun -n pkghive-core
%systemd_preun pkghive-node.service

%postun -n pkghive-core
%systemd_postun_with_restart pkghive-node.service

%if %{with dashboard}
%post -n pkghive-plugin-dashboard
# One secret per machine, generated on first install and kept across upgrades
if grep -q '^SECRET_KEY_BASE=$' %{_sysconfdir}/pkghive/dashboard.env 2>/dev/null; then
    key=$(openssl rand -hex 48)
    sed -i "s|^SECRET_KEY_BASE=\$|SECRET_KEY_BASE=${key}|" %{_sysconfdir}/pkghive/dashboard.env
fi
%systemd_post pkghive-dashboard.service

%preun -n pkghive-plugin-dashboard
%systemd_preun pkghive-dashboard.service

%postun -n pkghive-plugin-dashboard
%systemd_postun_with_restart pkghive-dashboard.service
%endif

# ---------------------------------------------------------------- files
%files -n pkghive-core
%license LICENSE
%doc README.md
%{_bindir}/pkghive
%dir %{_datadir}/pkghive
%{_datadir}/pkghive/pkghive_access.py
%{_datadir}/pkghive/pkghive_cache.py
%{_datadir}/pkghive/pkghive_control.py
%{_datadir}/pkghive/pkghive_identity.py
%{_datadir}/pkghive/pkghive_tls.py
%{_datadir}/pkghive/pkghive_config.py
%{_datadir}/pkghive/pkghive_node_info.py
%{_datadir}/pkghive/pkghive_node_search.py
%{_datadir}/pkghive/pkghive_node_server.py
%{_datadir}/pkghive/pkghive_plugins.py
%{_datadir}/pkghive/pkghive_prune.py
%{_datadir}/pkghive/pkghive_stats.py
%{_datadir}/pkghive/pkghive_tui.py
%{_datadir}/pkghive/pkghive_upgrade.py
%{_datadir}/pkghive/pkghive_warm.py
%{_unitdir}/pkghive-node.service
%{_prefix}/lib/firewalld/services/pkghive.xml
%config(noreplace) %{_sysconfdir}/dnf/libdnf5.conf.d/20-pkghive.conf
%dir %{_sysconfdir}/pkghive
%config(noreplace) %{_sysconfdir}/pkghive/config.toml
%ghost %config(noreplace) %attr(0600,root,root) %{_sysconfdir}/pkghive/control-token
%dir %{_sharedstatedir}/pkghive

%files -n pkghive-plugin-vault
%{_datadir}/pkghive/pkghive_vault.py

%files -n pkghive-server
%dir %{_docdir}/pkghive-server
%dir %{_unitdir}/pkghive-node.service.d
%{_unitdir}/pkghive-node.service.d/10-vault.conf

%if %{with dashboard}
%files -n pkghive-plugin-dashboard
%{_prefix}/lib/pkghive-dashboard
%{_unitdir}/pkghive-dashboard.service
%config(noreplace) %attr(0640,root,root) %{_sysconfdir}/pkghive/dashboard.env

%files -n pkghive-dashboard
%dir %{_docdir}/pkghive-dashboard

%files -n pkghive-full
%dir %{_docdir}/pkghive-full
%endif

%changelog
* Mon Dec 07 2026 Austin Klein <austin@ajklein.io> - 0.1.0-0.1
- First packaging of the prototype
