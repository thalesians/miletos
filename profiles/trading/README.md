# ΜΙΛΗΤΟΣ trading profile

Low-latency build for electronic trading:  PROFILE=trading ./prep.sh -t pc

- Real-time kernel (PREEMPT_RT), tickless isolated CPUs, 1000 Hz, explicit huge
  pages (the real-time kernel has no transparent huge pages)
- CPU isolation: at boot (ISOLATE_CPUS=2-7 when building) and/or at runtime
  via cgroups (automatic: everything except CPU 0's core is reserved)
- Performance governor, CPUs kept out of deep idle states, IRQs on
  housekeeping CPUs
- Clock sync: chrony with hardware timestamping; linuxptp for PTP networks
- Tools: miletos-isolated (run a program on the isolated CPUs, SCHED_FIFO),
  miletos-latency-check (show the tuning, run cyclictest), cyclictest,
  numactl, lstopo, ethtool

Files here: kernel-*.frag (kernel options), cmdline (boot arguments),
packages.txt, enable.txt, overlay/ (copied onto the image).
