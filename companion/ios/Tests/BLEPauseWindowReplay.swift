import Foundation

@main enum BLEPauseWindowReplay {
    static func main() {
        let start = 10.0
        precondition(BLEFrameWindow.shouldContinue(started:start,now:11.3))
        precondition(!BLEFrameWindow.shouldContinue(started:start,now:12.2))
        precondition(!BLEFrameWindow.shouldContinue(started:start,now:9))
        precondition(BLEFrameWindow.isRecent(created:51.4,now:53))
        precondition(!BLEFrameWindow.isRecent(created:51.4,now:60))
        for opcode: UInt8 in [0x72,0x73,0x75,0x76,0x77] {
            let writing = BLEFrameWindow.Write(code:opcode,batchStartedAt:start)
            precondition(!BLEFrameWindow.isExpiredContinuation(writing,now:10.6))
            precondition(BLEFrameWindow.isExpiredContinuation(writing,now:12.4))
        }
        precondition(!BLEFrameWindow.isExpiredContinuation(.init(code:0x71,batchStartedAt:start),now:20))
        precondition(!BLEFrameWindow.isExpiredContinuation(.init(code:0x74,batchStartedAt:start),now:20))
        print("BLE fresh batching and narrow expired-continuation recovery passed")
    }
}
