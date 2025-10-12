# PkgHive

- Developer: Austin Klein  
- Contact: Austin@KleinDesigns.tech  
- Repository: https://github.com/AustinKlein/Dragonfly 

## Problem Statement
As a developer in a home lab setting, I find myself consistently re-downloading the same rpm packages for system upgrades across many project VMs. This process takes more time to do via the internet than it would take to send these RPM packages locally. Additionally, and more importantly, when downloading system upgrades that may be up to 4 GB in size, this can really eat up bandwidth allowances and throughput to the internet.  

The idea behind PkgHive is to create a distributed system that uses multicast DNS (mDNS) to allow Fedora Workstations to discover and download RPM packages from other Fedora Workstations that already have the required versions if possible and then to fall back to the internet if not. 

## Blind Assumptions for Proof-Of-Concept
- Newer package versions are always better
- Upgrading packages will never break current compatibility
- We aren't worried about the security implications of "bad actors" on the network
  - (There is no authentication or validation of the packages coming from other nodes)

## Tentative Development Road-Map 
- [ ] Now:
  - [X] Choose a language to develop in: **Python**
  - [ ] Create a mock-up version of the system as proof-of-concept
    - [ ] Make fake templates for the packages with metadata
    - [ ] Choose a local package directory
    - [ ] Add some fake packages
- [ ] Future (Possible) Improvements: 
  - [ ] Use Phoenix Framework to create a web interface
  - [ ] Use a database to store the packages
  - [ ] Add a GUI
  - [ ] Add a web interface

### Mock-up Version
The mock-up or "proof-of-concept" version of PkgHive will not download the versions of the programs from the other machines on the networks for this implementation of the program. It will use mDNS to discover other "Nodes" on the network and pull manifest data for the versions of packages hosted on the other nodes. After pulling this in, the requesting node will compare to the local versions and decide which versions it wants. This will be output to the user to show what would be downloaded from the other nodes. This will prove that the system is working in a distributed fashion.

### Future Complete Version
The vision for PkgHive is for a user to type `sudo dnf install pkghive` and have their system download the binary, and it will automatically set `keepcache=True` in the dnf.conf file so that the binary RPM files are kept intact and not deleted after installation on the local machine. This will have the effect of making that machine a "de-facto mirror" for the local network. 

Security concerns will need to also be addressed, so mDNS spoofs cannot send malicious versions of rpm binaries to other users. This would be a clear and easy attack vector to exploit. 

Finally, a complete version would also have a dashboard which could be used to visualize rpm package versions across all participating nodes in the network and to possibly have some querying capabilities.


#### Sample Architecture (GenAI Assisted Explanation)
```text
┌─────────────────┐         ┌─────────────────┐
│   Host/Client   │         │   Host/Client   │
│  (Port 5353)    │◄───────►│  (Port 5353)    │
│                 │  mDNS   │                 │
│ Packages:       │         │ Packages:       │
│ - app-1.0.0     │         │ - app-1.2.0     │
│ - lib-2.1.0     │         │ - lib-2.1.0     │
└─────────────────┘         └─────────────────┘
         │                           │
         │                           │
         └───────────┬───────────────┘
                     │ mDNS Discovery
                     ▼
            ┌─────────────────┐
            │  Update Client  │
            │                 │
            │ Query: "app"    │
            │ Responses:      │
            │ - 1.0.0 (host1) │
            │ - 1.2.0 (host2) │
            └─────────────────┘
```

