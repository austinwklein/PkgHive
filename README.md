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
The mock-up or "proof-of-concept" version of PkgHive will not actually download the versions of the programs from the other machines on the networks. It will utilize mDNS for discovery of other "Nodes" on the network and pull manifest data for the versions of packages hosted on the other nodes. After pulling this in, the requesting node will compare to the local versions and decide which versions it wants. 