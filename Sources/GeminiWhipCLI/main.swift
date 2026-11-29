import Darwin
import Foundation
import GeminiWhipCore

let runner = Runner()
let exitCode = runner.execute(Array(CommandLine.arguments.dropFirst()))
exit(exitCode)
