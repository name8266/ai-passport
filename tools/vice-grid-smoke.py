#!/usr/bin/env python3
"""Bench-only BLE test. It does not flash the board or use any real location."""
import asyncio
import struct

SERVICE = "fe506e00-495c-4645-bbdb-aaa7f7e530a1"
INPUT = "fe506e01-495c-4645-bbdb-aaa7f7e530a1"
STREETS = [(-75, -30, 75, -30), (-25, -88, -25, 70), (38, -88, 38, 70)]

def frame(seq: int, distance: int) -> list[bytes]:
    route = [(0, 0), (0, -max(8, distance)), (70, -max(8, distance)), (70, -140)]
    body = [struct.pack("<BBBBHHHBBB", 0x71, seq, len(route), 2, distance,
                        distance + 110, 0, 36, 25, len(STREETS))]
    body.append(bytes((0x72, seq, 0, len(route))) +
                b"".join(struct.pack("<hh", *point) for point in route))
    for i in range(0, len(STREETS), 2):
        roads = STREETS[i:i + 2]
        body.append(bytes((0x75, seq, i, len(roads))) +
                    b"".join(struct.pack("<hhhh", *road) for road in roads))
    body.append(bytes((0x73, seq)))
    assert all(len(p) <= 20 for p in body)
    return body

async def main() -> None:
    from bleak import BleakClient, BleakScanner

    board = await BleakScanner.find_device_by_filter(
        lambda _device, data: SERVICE in data.service_uuids, timeout=12.0
    )
    if board is None:
        raise SystemExit("ViceGrid not found. Check power and disconnect other clients.")
    async with BleakClient(board, timeout=18) as client:
        for seq, m in enumerate((110, 95, 80, 65), 1):
            for pkt in frame(seq, m):
                await client.write_gatt_char(INPUT, pkt, response=True)
            print(f"Device accepted simulated {m} m frame", flush=True)
            await asyncio.sleep(1)
        print("Waiting 6 seconds: the screen must clear the stale turn.", flush=True)
        await asyncio.sleep(6)
        for pkt in frame(5, 55):
            await client.write_gatt_char(INPUT, pkt, response=True)
        print("Device accepted recovery frame. Disconnecting.", flush=True)

if __name__ == "__main__":
    asyncio.run(main())
