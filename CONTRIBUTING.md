# Contributing

Report bugs in the [issues](https://github.com/1mb-dev/wayhome/issues), and take keys, tokens and public addresses out of any log first. Report security faults [privately](https://github.com/1mb-dev/wayhome/security/policy). Send fixes as pull requests to `main`.

```bash
git clone --recurse-submodules https://github.com/1mb-dev/wayhome.git
cd wayhome
make lint          # needs shellcheck
make format-check
make test-unit     # changes nothing on the system
make test-docker   # the whole setup on Debian 13, in containers
```

CI runs all four. `make test-docker` needs Docker with privileged containers and WireGuard in the kernel. Setup's kernel settings reach the machine Docker runs on and stay until it restarts.
