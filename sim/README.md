# MANET & RF Path Simulator (`sim/`)

A standalone, embeddable interactive JavaScript RF propagation and MANET topology simulator. Designed for technical documentation, manuals, presentations, and educational visual demonstrations.

---

## 🌟 Key Features

- **Dependency-Free Standalone File**: Zero external libraries, zero build tools. Open `sim/index.html` directly in any web browser.
- **Dual-Band & Triple-Band MANET Hardware Modeling**: 
  - **Dual-Band Node**: Radio 1 (2.4 GHz) + Radio 2 (5.8 GHz).
  - **Triple-Band HaLow Node**: Radio 1 (900 MHz Wi-Fi HaLow Quectel FGH100M-H / Morse Micro MM6108, 27 dBm TX power) + Radio 2 (2.4 GHz) + Radio 3 (5.8 GHz).
- **Sub-GHz & Wi-Fi Channel Bandwidth Tuning**: Supports 1 MHz, 2 MHz, 4 MHz, 8 MHz for 802.11ah HaLow, and 5 MHz, 10 MHz, 20 MHz, 40 MHz, 80 MHz for 2.4/5.8 GHz MANET radios.
- **Theoretical Pessimistic Bandwidth Estimation**: Calculates SNR and pessimistic effective throughput (Mbps) using Shannon-Hartley capacity combined with 802.11 MAC overhead penalties and MCS rate caps (including 802.11ah HaLow MCS 0-10 rates).
- **Real-Time RF Path Loss Calculations**: Computes theoretical Free Space Path Loss (FSPL) and antenna gains in real-time as nodes and obstacles are moved.
- **Obstacle Attenuation**: Supports draggable/resizable buildings, tree stands, light walls, and custom obstacles with configurable RF loss (dB).
- **Directional & Omnidirectional Antennas**: Models directional radiation cones with configurable bearing and beamwidth.
- **Dynamic MANET Shortest-Path Routing**: Automatically computes shortest path routing across valid RF links (Dijkstra algorithm) and renders animated packet flows along the active path.
- **Interactive Link Details**: Click any link to inspect FSPL, obstacle loss, estimated RX (dBm), noise floor, SNR, and estimated throughput (Mbps) for both frequency bands.

---

## 🚀 Quick Start & Embedding

### 1. Direct Usage
Simply open `sim/index.html` in any modern browser:

```bash
open sim/index.html
```

### 2. Embedding in Documentation or Presentations
To embed the simulator inside an iframe within your documentation or slide deck:

```html
<iframe 
  src="sim/index.html" 
  width="100%" 
  height="600px" 
  style="border: 1px solid #1e293b; border-radius: 8px;"
  title="MANET RF Simulator">
</iframe>
```

---

## 📐 RF, Noise & Bandwidth Physics Model

### 1. Free Space Path Loss (FSPL)
$$\text{FSPL (dB)} = 32.44 + 20 \log_{10}(d_{\text{km}}) + 20 \log_{10}(f_{\text{MHz}})$$

### 2. Received Signal Power ($\text{RX}_{\text{dBm}}$)
$$\text{RX (dBm)} = P_{\text{tx}} + G_{\text{tx}} + G_{\text{rx}} - \text{FSPL} - L_{\text{obstacles}}$$

### 3. Thermal Noise Floor & Receiver Noise Figure
$$N_{\text{thermal (dBm)}} = -174 + 10 \log_{10}(B_{\text{Hz}})$$
$$N_{\text{floor (dBm)}} = N_{\text{thermal}} + \text{NF}_{\text{receiver}} \quad (\text{NF} = 6\text{ dB})$$

For example:
- 20 MHz Channel: $N_{\text{floor}} \approx -95\text{ dBm}$
- 40 MHz Channel: $N_{\text{floor}} \approx -92\text{ dBm}$
- 80 MHz Channel: $N_{\text{floor}} \approx -89\text{ dBm}$

### 4. Signal-to-Noise Ratio (SNR)
$$\text{SNR (dB)} = \text{RX}_{\text{dBm}} - N_{\text{floor (dBm)}}$$

### 5. Theoretical Pessimistic Throughput Estimation
$$C_{\text{shannon}} = B_{\text{Hz}} \cdot \log_2\left(1 + 10^{\text{SNR}/10}\right) \text{ bps}$$
$$\text{Pessimistic Bandwidth (Mbps)} = \min\left(\text{MCS}_{\text{max}}, 0.50 \times C_{\text{shannon}}\right)$$

Where a 50% MAC overhead multiplier accounts for 802.11 CSMA/CA contention, framing overhead, and ACK delays.

---

## 🏗 Modular Architecture

```
sim/index.html
│
├── World Data Model (world.nodes[].radios[2g, 5g], world.obstacles)
├── RF Engine (RF.distanceKm, RF.freeSpacePathLoss, RF.antennaGain, RF.calculatePessimisticBandwidth, RF.calculateLink)
├── Topology Router (Topology.computeAllLinks, Topology.shortestPath)
├── Canvas Renderer (Renderer.drawGrid, Renderer.drawNode, Renderer.drawLink, Renderer.drawActiveRoute)
└── UI Controller (Property Editor, Event Listeners, Scale Bar)
```
