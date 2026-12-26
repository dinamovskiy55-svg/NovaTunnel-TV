# Generate original NovaTunnel icons using only Python standard library.
import pathlib, struct, zlib
root = pathlib.Path(__file__).resolve().parents[1] / "app"
def png(path, n):
    def chunk(t, d):
        return struct.pack(">I", len(d))+t+d+struct.pack(">I", zlib.crc32(t+d)&0xffffffff)
    data = bytearray()
    for y in range(n):
        data.append(0)
        for x in range(n):
            u,v=(x+.5)/n,(y+.5)/n
            hexagon=abs(u-.5)<=.39 and abs(v-.5)<=.44-.5*abs(u-.5)
            letter=(.28<u<.35 and .25<v<.75) or (.65<u<.72 and .25<v<.75) or (.28<u<.72 and .25<v<.75 and abs(v-(.25+(u-.32)*.5/.36))<.055)
            data.extend((72,223,191) if letter else (19,59,70) if hexagon else (8,20,33))
    path.write_bytes(b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",n,n,8,2,0,0,0))+chunk(b"IDAT",zlib.compress(data))+chunk(b"IEND",b""))
png(root/"icon.png",80)
png(root/"largeIcon.png",130)
