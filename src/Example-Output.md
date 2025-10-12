# After creation of node_search

```bash
user@fedora:~/Development/PkgHive$ python3 src/pkghive_node_search.py 
Searching for PkgHive nodes for 4.0 seconds...
Discovered 2 PkgHive node(s):

[1] node_name: NodeA
    service:    NodeA._pkghive._tcp.local.
    addresses:  10.22.23.159
    port:       5000
    properties:
       - node: NodeA
       - note: pkghive node w/ manifest

[2] node_name: NodeB
    service:    NodeB._pkghive._tcp.local.
    addresses:  10.22.23.159
    port:       5001
    properties:
       - node: NodeB
       - note: pkghive node w/ manifest
```

### Post-cache directory setup
This output shows that mDNS discovery will output the packages available. Then http is used to look them up (since there is a different limitation on data capacity)

```bash
user@fedora:~/Development/PkgHive$ python3 ./src/pkghive_node_search.py 
Searching for PkgHive nodes for 4.0s...

Discovered 2 PkgHive node(s):

[1] NodeA @ 10.22.23.159:5000
    properties: node=NodeA, pkgs=['vim', 'nano', 'curl', 'htop']
[2] NodeB @ 10.22.23.159:5001
    properties: node=NodeB, pkgs=['vim', 'nano', 'curl', 'htop']
```

```json
{
  "node": "NodeA",
  "ip": "10.22.23.159",
  "port": 5000,
  "packages": {
    "vim": "1.0",
    "nano": "1.1",
    "curl": "8.4.0",
    "htop": "3.2"
  },
  "manifests": {
    "vim": {
      "version": "1.0"
    },
    "nano": {
      "version": "1.1"
    },
    "curl": "8.4.0",
    "htop": {
      "some_meta": {
        "arch": "x86_64"
      },
      "version": "3.2"
    }
  }
}
```

