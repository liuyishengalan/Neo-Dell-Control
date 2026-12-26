#!/usr/bin/env python3
"""GPU-only FP32 load for Linux. Requires CUDA, cuBLAS and the NVIDIA driver."""

import argparse
import csv
import ctypes as ct
import sys
from collections import Counter
from contextlib import ExitStack
from time import monotonic

# NVML reports overlapping clock constraints, not the identity of their source.
CLOCK_EVENTS = {
    0x001: "idle",
    0x002: "app_clocks",
    0x004: "sw_power_cap",
    0x008: "hw_slowdown",
    0x010: "sync_boost",
    0x020: "sw_thermal",
    0x040: "hw_thermal",
    0x080: "hw_power_brake",
    0x100: "display_clock",
    0x200: "board_limit",
    0x400: "reliability",
}


def clock_events(mask):
    if mask is None:
        return "N/A"
    names = [name for flag, name in CLOCK_EVENTS.items() if mask & flag]
    unknown = mask & ~sum(CLOCK_EVENTS)
    if unknown:
        names.append(hex(unknown))
    return "|".join(names) or "none"


def clock_reader(nvml, device):
    query = getattr(nvml, "nvmlDeviceGetCurrentClocksEventReasons", None)
    if query is None:
        query = getattr(nvml, "nvmlDeviceGetCurrentClocksThrottleReasons", None)
    mask = ct.c_ulonglong()

    def read():
        if query is None or query(device, ct.byref(mask)):
            return None
        return mask.value

    return read


class Utilization(ct.Structure):
    _fields_ = [("gpu", ct.c_uint), ("memory", ct.c_uint)]


def check(function, *arguments):
    status = function(*arguments)
    if status:
        raise RuntimeError(f"{function.__name__} failed with status {status}")


def run(args, stack, output):
    cuda = ct.CDLL("libcudart.so")
    blas = ct.CDLL("libcublas.so")
    nvml = ct.CDLL("libnvidia-ml.so.1")
    check(cuda.cudaSetDevice, args.gpu)
    stack.callback(cuda.cudaDeviceReset)
    check(cuda.cudaSetDeviceFlags, 4)  # cudaDeviceScheduleBlockingSync
    bus = ct.create_string_buffer(32)
    check(cuda.cudaDeviceGetPCIBusId, bus, len(bus), args.gpu)
    check(nvml.nvmlInit_v2)
    stack.callback(nvml.nvmlShutdown)
    device, handle = ct.c_void_p(), ct.c_void_p()
    check(nvml.nvmlDeviceGetHandleByPciBusId_v2, bus.value, ct.byref(device))
    name = ct.create_string_buffer(128)
    check(nvml.nvmlDeviceGetName, device, name, len(name))
    read_events = clock_reader(nvml, device)

    def sample():
        draw, limit, temp, clock = (ct.c_uint() for _ in range(4))
        usage = Utilization()
        check(nvml.nvmlDeviceGetPowerUsage, device, ct.byref(draw))
        check(nvml.nvmlDeviceGetTemperature, device, 0, ct.byref(temp))
        check(nvml.nvmlDeviceGetUtilizationRates, device, ct.byref(usage))
        check(nvml.nvmlDeviceGetClockInfo, device, 0, ct.byref(clock))
        result = nvml.nvmlDeviceGetEnforcedPowerLimit(device, ct.byref(limit))
        return (
            usage.gpu,
            draw.value / 1000,
            None if result else limit.value / 1000,
            temp.value,
            clock.value,
            read_events(),
        )

    check(blas.cublasCreate_v2, ct.byref(handle))
    stack.callback(blas.cublasDestroy_v2, handle)
    n = 4096
    size = ct.c_size_t(n * n * ct.sizeof(ct.c_float))
    a, b, c = (ct.c_void_p() for _ in range(3))
    for matrix in (a, b, c):
        check(cuda.cudaMalloc, ct.byref(matrix), size)
        stack.callback(cuda.cudaFree, matrix)
        check(cuda.cudaMemset, matrix, 0x3C, size)
    alpha, beta = ct.c_float(1), ct.c_float(0)
    check(cuda.cudaDeviceSynchronize)
    sample()
    log = None
    if output:
        log = csv.writer(output)
        log.writerow(
            [
                "elapsed_s",
                "gpu_pct",
                "draw_W",
                "enforced_limit_W",
                "gpu_C",
                "clock_MHz",
                "clock_event_mask",
                "clock_events",
            ]
        )

    print(f"{name.value.decode()}  [{bus.value.decode()}]  |  FP32 SGEMM  |  {args.seconds} s")
    print("   Time     GPU       Draw      Limit    Temp      Clock   Clock events", flush=True)
    count = total = peak = hottest = 0
    seen = Counter()
    start = monotonic()
    next_sample, next_print = 0.2, 1
    while True:
        check(
            blas.cublasSgemm_v2,
            handle,
            0,
            0,
            n,
            n,
            n,
            ct.byref(alpha),
            a,
            n,
            b,
            n,
            ct.byref(beta),
            c,
            n,
        )
        check(cuda.cudaDeviceSynchronize)
        elapsed = monotonic() - start
        done = elapsed >= args.seconds
        if not done and elapsed < next_sample:
            continue
        use, watts, limit, temp, clock, mask = sample()
        events = clock_events(mask)
        seen.update(events.split("|"))
        count += 1
        total += watts
        peak = max(peak, watts)
        hottest = max(hottest, temp)
        next_sample = (int(elapsed * 5) + 1) / 5
        if log:
            log.writerow([round(elapsed, 4), use, watts, limit, temp, clock, mask, events])
        if done or elapsed >= next_print:
            cap = f"{limit:.1f} W" if limit is not None else "N/A"
            print(
                f"{elapsed:6.1f}s   {use:4}%   {watts:6.1f} W   {cap:>8}   {temp:3} C   "
                f"{clock:4} MHz   {events}",
                flush=True,
            )
            if output:
                output.flush()
            next_print = int(elapsed) + 1
        if done:
            break
    print(
        f"{elapsed:.3f} s  |  Mean {total / count:.1f} W  |  Peak {peak:.1f} W  |  Max {hottest} C"
    )
    print(
        f"Clock events ({count} samples)  |  " + "  |  ".join(f"{k} {v}" for k, v in seen.items())
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("seconds", type=int, help="GPU load duration in whole seconds")
    parser.add_argument("--gpu", type=int, default=0, help="CUDA device index (default 0)")
    parser.add_argument("--csv", metavar="FILE", help="write 5 Hz samples to a new CSV file")
    args = parser.parse_args()
    if args.seconds <= 0 or not 0 <= args.gpu <= 2**31 - 1:
        parser.error("seconds must be positive and the GPU index must be non-negative")
    try:
        with ExitStack() as stack:
            if args.csv:
                with open(args.csv, "x", newline="", encoding="utf-8") as output:
                    run(args, stack, output)
            else:
                run(args, stack, None)
    except KeyboardInterrupt:
        print("\nStopped.", file=sys.stderr)
        return 130
    except (AttributeError, OSError, RuntimeError) as error:
        parser.exit(1, f"GPU test failed. {error}\n")


if __name__ == "__main__":
    sys.exit(main())
