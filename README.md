# Booth-Wallace Multiplier - Multi-Architecture ASIC PPA Analysis

## Project Scope

This project compares the PPA performance of a pipelined
Booth-Wallace multiplier across different final adder
architectures under identical ASIC implementation conditions.

| Adder Architecture | Implementation Status |
|---|---|
| Ripple Carry Adder (RCA) | PPA optimization in progress |
| Carry Lookahead Adder (CLA) | PPA optimization in progress |
| Kogge-Stone Adder (KSA) | Multi-corner timing closed at 100 MHz |

The current results correspond to the optimized KSA implementation.
RCA and CLA results will be included upon completion of their PPA analyses.

## Overview

A 4-stage pipelined multiplier implemented in SystemVerilog
using Radix-4 Booth encoding, Wallace tree reduction and
a Kogge-Stone final adder (KSA).

The design was implemented using the OpenLane RTL-to-GDSII
flow with SKY130 technology and optimized for power,
performance and area (PPA) at 100 MHz.

## Architecture

- Radix-4 Booth encoder
- Partial product generation
- Wallace tree reduction
- Kogge-Stone prefix adder
- Pipelined datapath

## Tools

- SystemVerilog
- Vivado — functional verification
- OpenLane — ASIC implementation
- SKY130A — 130 nm technology
- Yosys, OpenROAD, OpenSTA, Magic and Netgen

## Optimization Methodology

| Run | Optimization | Worst Setup Slack (ns) |
|---|---|---:|
| Baseline | Initial implementation | -1.46 |
| OPT1 | Synthesis strategy and cell sizing | -0.84 |
| OPT2 | Setup slack margin optimization | -0.71 |
| OPT3 | CTS clustering optimization | -0.70 |
| OPT4 | AREA 3 synthesis and restored CTS settings | -0.30 |
| OPT5 | Hold repair margin optimization | -0.34 |
| OPT6 | Balanced setup and hold optimization | +0.35 |

Exploration of nine synthesis strategies identified AREA 3
as the best estimated delay strategy for the KSA design.

Critical-path analysis revealed excessive hold-buffer
insertion affecting slow-corner setup timing. Optimizing
hold repair margins reduced the post-CTS hold buffer count
from 535 to 4 and achieved multi-corner timing closure
without RTL modifications or relaxing timing constraints.

## Final PPA Results

| Parameter | Baseline | Optimized (OPT6) |
|---|---:|---:|
| Clock Frequency | 100 MHz | 100 MHz |
| Worst Setup Slack | -1.46 ns | +0.35 ns |
| Typical Setup-Path Arrival | 4.86 ns | 3.87 ns |
| Total Negative Slack | -26.82 ns | 0.00 ns |
| Estimated Power | 24.2 mW | 24.1 mW |
| Core Area | 0.176 mm² | 0.195 mm² |
| Synthesized Cells | 8,169 | 11,020 |
| DRC Violations | 0 | 0 |
| LVS Errors | 0 | 0 |

## Multi-Corner Timing Analysis

| RC Extraction Corner | Setup Slack | Hold Slack |
|---|---:|---:|
| MIN | +0.74 ns | +0.03 ns |
| NOM | +0.51 ns | +0.03 ns |
| MAX | +0.35 ns | +0.04 ns |

## Key Achievements

- Achieved multi-corner timing closure at 100 MHz.
- Improved worst-case setup slack by 1.81 ns.
- Reduced typical setup-path arrival time by 20.4%.
- Achieved zero setup WNS and TNS.
- Achieved DRC-clean and LVS-clean implementation.

Antenna and maximum fanout violation repair is deferred.

## Repository Structure

- src/ — SystemVerilog RTL modules
- tb/ — Functional verification testbench
- config.json — Final KSA OPT6 OpenLane configuration
- README.md — Architecture, optimization and PPA results
