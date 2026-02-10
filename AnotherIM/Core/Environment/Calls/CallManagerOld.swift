import CallKit

// final class CallManager: NSObject {
//     let shared = CallManager()
//
//     override init() {
//         super.init()
//     }
// }

// class CallManager: NSObject, CXProviderDelegate {
//     private(set) static var instance: CallManager?
//
//     static func initializeCallManager() {
//         if isAvailable {
//             if instance == nil {
//                 instance = CallManager()
//             }
//         } else {
//             instance = nil
//         }
//     }
//
//     private let pushRegistry: PKPushRegistry
//
//     private let provider: CXProvider
//     private let callController: CXCallController
//
//     private(set) var currentCall: Call?
//     private(set) var currentConnection: RTCPeerConnection?
//
//     weak var delegate: CallManagerDelegate? {
//         didSet {
//             if currentCall != nil {
//                 delegate?.callDidStart(self)
//                 if let peerConnection = currentConnection {
//                     for transceiver in peerConnection.transceivers {
//                         self.peerConnection(peerConnection, didStartReceivingOn: transceiver)
//                     }
//                 }
//             }
//         }
//     }
//
//     private var establishingSessions: [JingleManager.Session] = []
//
//     private(set) var session: JingleManager.Session?
//
//     private var localCandidates: [RTCIceCandidate] = []
//
//     private let dispatcher = QueueDispatcher(label: "CallManager")
//
//     override private init() {
//         let config = CXProviderConfiguration()
//         if #available(iOS 13.0, *) {
//             if let image = UIImage(systemName: "message.fill") {
//                 config.iconTemplateImageData = image.pngData()
//             }
//         } else {
//             if let image = UIImage(named: "message.fill") {
//                 config.iconTemplateImageData = image.pngData()
//             }
//         }
//         config.includesCallsInRecents = false
//         config.supportsVideo = true
//         config.maximumCallsPerCallGroup = 1
//         config.maximumCallGroups = 1
//         config.supportedHandleTypes = [.generic]
//
//         provider = CXProvider(configuration: config)
//         callController = CXCallController()
//         pushRegistry = PKPushRegistry(queue: nil)
//         super.init()
//         provider.setDelegate(self, queue: nil)
//
//         pushRegistry.delegate = self
//         pushRegistry.desiredPushTypes = [.voIP]
//     }
//
//     private func changeCallState(_ state: Call.State) {
//         currentCall?.state = state
//         delegate?.callStateChanged(self)
//     }
//
//     func reportIncomingCall(_ call: Call, completionHandler: @escaping (Result<Void, Error>) -> Void) {
//         let update = CXCallUpdate()
//
//         let rosterModule: RosterModule? = XmppService.instance.getClient(for: call.account)?.modulesManager.getModule(RosterModule.ID)
//         let name = rosterModule?.rosterStore.get(for: JID(call.jid))?.name ?? call.jid.stringValue
//         update.localizedCallerName = name
//         update.supportsGrouping = false
//         update.supportsUngrouping = false
//         update.supportsHolding = false
//         provider.configuration.supportsVideo = call.media.contains(.video)
//         update.hasVideo = AVCaptureDevice.authorizationStatus(for: .video) == .authorized && call.media.contains(.video)
//         update.remoteHandle = call.media.contains(.video) ? CXHandle(type: .generic, value: call.jid.stringValue) : nil
//         configureAudioSession()
//         provider.reportNewIncomingCall(with: call.uuid, update: update, completion: { err in
//             guard let error = err else {
//                 print("error of the incoming call..")
//                 self.dispatcher.sync {
//                     self.currentCall = call
//                     self.session = JingleManager.instance.session(forCall: call)
//                     self.session?.delegate = self
//                     call.webrtcSid = String(UInt64.random(in: UInt64.min ... UInt64.max))
//
//                     XmppService.instance.onCall = true
//                     self.changeCallState(.ringing)
//                 }
//                 completionHandler(.success(()))
//                 return
//             }
//
//             guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
//                 completionHandler(.failure(ErrorCondition.not_authorized))
//                 AVCaptureDevice.requestAccess(for: .audio, completionHandler: { _ in })
//                 if call.media.contains(.video) {
//                     AVCaptureDevice.requestAccess(for: .video, completionHandler: { _ in })
//                 }
//                 return
//             }
//
//             completionHandler(.failure(error))
//         })
//     }
//
//     func reportOutgoingCall(_ call: Call, completionHandler: @escaping (Result<Void, Error>) -> Void) {
//         dispatcher.sync {
//             guard self.currentCall == nil else {
//                 completionHandler(.failure(ErrorCondition.conflict))
//                 return
//             }
//         }
//         currentCall = call
//
//         let rosterModule: RosterModule? = XmppService.instance.getClient(for: call.account)?.modulesManager.getModule(RosterModule.ID)
//         let name = rosterModule?.rosterStore.get(for: JID(call.jid))?.name ?? call.jid.stringValue
//
//         let startCallAction = CXStartCallAction(call: call.uuid, handle: CXHandle(type: .generic, value: call.jid.stringValue))
//         startCallAction.isVideo = call.media.contains(.video)
//         startCallAction.contactIdentifier = name
//         let transaction = CXTransaction(action: startCallAction)
//         print("reporting outgoing call: \(call.uuid)")
//         callController.request(transaction, completion: { err in
//             guard let error = err else {
//                 self.changeCallState(.ringing)
//                 completionHandler(.success(()))
//                 return
//             }
//             completionHandler(.failure(error))
//         })
//     }
//
//     func acceptedOutgoingCall(_ call: Call, by jid: JID, completionHandler: @escaping (Result<Void, ErrorCondition>) -> Void) {
//         guard let currentCall = currentCall, call.account == currentCall.account, call.jid == currentCall.jid, call.sid == currentCall.sid else {
//             completionHandler(.failure(.item_not_found))
//             return
//         }
//
//         changeCallState(.connecting)
//         if call.sessionId != nil {
//             session = JingleManager.instance.session(forCall: currentCall)
//         } else {
//             session = JingleManager.instance.session(for: call.account, with: jid, sid: call.sid)
//         }
//         generateLocalDescription(completionHandler: { result in
//             switch result {
//             case .success(let sdp):
//                 guard let session = self.session else {
//                     completionHandler(.failure(.item_not_found))
//                     return
//                 }
//                 session.initiate(contents: sdp.contents, bundle: sdp.bundle, completionHandler: nil)
//                 completionHandler(.success(()))
//
//             case .failure(let err):
//                 completionHandler(.failure(err))
//             }
//         })
//     }
//
//     func declinedOutgoingCall(_ call: Call) {
//         guard let currentCall = currentCall, call.account == currentCall.account, call.jid == currentCall.jid, call.sid == currentCall.sid else {
//             return
//         }
//         endCall(currentCall)
//     }
//
//     func terminateCall(for account: BareJID, with jid: BareJID) {
//         guard let currentCall = currentCall, account == currentCall.account, jid == currentCall.jid else {
//             return
//         }
//         endCall(currentCall)
//     }
//
//     private(set) var localVideoSource: RTCVideoSource?
//     private(set) var localVideoTrack: RTCVideoTrack?
//     private(set) var localAudioTrack: RTCAudioTrack?
//     private(set) var localCapturer: RTCCameraVideoCapturer?
//     private(set) var localCameraDeviceID: String?
//
//     func reset() {
//         print("resetting call manager")
//         DispatchQueue.main.async {
//             UIApplication.shared.isIdleTimerDisabled = false
//         }
//         currentCall = nil
//         currentConnection?.close()
//         currentConnection = nil
//         if localCapturer != nil {
//             localCameraDeviceID = nil
//             localCapturer?.stopCapture(completionHandler: {
//                 self.localCapturer = nil
//             })
//         }
//         localVideoTrack = nil
//         localAudioTrack = nil
//         localVideoSource = nil
//         session = nil
//         delegate?.callDidEnd(self)
//         delegate = nil
//         DispatchQueue.main.async {
//             for session in self.establishingSessions {
//                 _ = session.terminate()
//             }
//             self.establishingSessions.removeAll()
//             (UIApplication.shared.delegate as? AppDelegate)?.initiateBackgroundTask()
//         }
//         XmppService.instance.onCall = false
//     }
//
//     func providerDidReset(_: CXProvider) {
//         print("provider did reset!")
//         reset()
//     }
//
//     func provider(_: CXProvider, perform action: CXStartCallAction) {
//         guard let call = currentCall else {
//             action.fail()
//             reset()
//             return
//         }
//
//         initiateWebRTC(for: call, completionHandler: { result in
//             switch result {
//             case .success:
//                 DispatchQueue.main.async {
//                     self.showCallController()
//                 }
//                 if let peerConnection = self.currentConnection {
//                     peerConnection.offer(for: VideoCallController.defaultCallConstraints, completionHandler: { sdpOffer, _ in
//                         guard sdpOffer != nil else {
//                             action.fail()
//                             return
//                         }
//                         print("generated local description:", sdpOffer!.sdp)
//                         let (sdp, sid) = SDP.parse(sdpString: sdpOffer!.sdp, creator: .initiator)!
//                         call.webrtcSid = sid
//                         peerConnection.setLocalDescription(RTCSessionDescription(type: .offer, sdp: sdp.toString(withSid: sid)), completionHandler: { err in
//                             if err == nil {
//                                 action.fulfill()
//                                 // here we need to intiate JingleSession(s)
//                                 DispatchQueue.main.async {
//                                     self.initiateSignaling(sdp, completionHandler: { result in
//                                         print("stated session establishment with result:", result)
//                                     })
//                                 }
//                             } else {
//                                 action.fail()
//                             }
//                         })
//                     })
//                 } else {
//                     action.fail()
//                 }
//
//             case .failure:
//                 action.fail()
//             }
//         })
//     }
//
//     private func initiateSignaling(_: SDP, completionHandler: @escaping (Result<Void, Error>) -> Void) {
//         guard let call = currentCall, let client = XmppService.instance.getClient(for: call.account), let presenceModule: PresenceModule = client.modulesManager.getModule(PresenceModule.ID) else {
//             completionHandler(.failure(ErrorCondition.item_not_found))
//             return
//         }
//
//         guard let presences = presenceModule.presenceStore.getPresences(for: call.jid)?.values, !presences.isEmpty else {
//             provider.reportCall(with: call.uuid, endedAt: Date(), reason: .failed)
//             completionHandler(.failure(ErrorCondition.internal_server_error))
//             return
//         }
//
//         var withJingle: [JID] = []
//         var withJMI: [JID] = []
//         for presence in presences {
//             if let jid = presence.from, let capsNode = presence.capsNode {
//                 if let features = DBCapabilitiesCache.instance.getFeatures(for: capsNode) {
//                     if features.contains(JingleModule.XMLNS), features.contains(Jingle.Transport.ICEUDPTransport.XMLNS), features.contains("urn:xmpp:jingle:apps:rtp:audio") {
//                         withJingle.append(jid)
//                         if features.contains(JingleModule.MESSAGE_INITIATION_XMLNS) {
//                             withJMI.append(jid)
//                         }
//                     }
//                 }
//             }
//         }
//         guard !withJingle.isEmpty else {
//             completionHandler(.failure(ErrorCondition.item_not_found))
//             return
//         }
//
//         if withJMI.count == withJingle.count {
//             guard let session = JingleManager.instance.open(for: client.sessionObject, with: JID(call.jid), sid: call.sid, role: .initiator, initiationType: .message) else {
//                 completionHandler(.failure(ErrorCondition.conflict))
//                 return
//             }
//             call.sessionId = session.id
//             session.delegate = self
//             session.initiate(descriptions: call.media.map { Jingle.MessageInitiationAction.Description(xmlns: "urn:xmpp:jingle:apps:rtp:1", media: $0.rawValue) }, completionHandler: nil)
//         } else {
//             // we need to establish multiple 1-1 sessions...
//             generateLocalDescription(completionHandler: { result in
//                 switch result {
//                 case .failure:
//                     self.reset()
//                 case .success(let sdp):
//                     var established = 0
//                     for jid in withJingle {
//                         if let session = JingleManager.instance.open(for: client.sessionObject, with: jid, sid: call.sid, role: .initiator, initiationType: .iq) {
//                             session.delegate = self
//                             self.establishingSessions.append(session)
//                             established = established + 1
//                             session.initiate(contents: sdp.contents, bundle: sdp.bundle, completionHandler: nil)
//                         }
//                     }
//
//                     if established == 0 {
//                         completionHandler(.failure(ErrorCondition.conflict))
//                     }
//                 }
//             })
//         }
//     }
//
//     private func generateLocalDescription(completionHandler: @escaping (Result<SDP, ErrorCondition>) -> Void) {
//         if let peerConnection = currentConnection {
//             peerConnection.offer(for: VideoCallController.defaultCallConstraints, completionHandler: { description, error in
//                 guard let desc = description, let (sdp, sid) = SDP.parse(sdpString: desc.sdp, creator: .initiator), let webrtcSid = self.currentCall?.webrtcSid else {
//                     completionHandler(.failure(.internal_server_error))
//                     return
//                 }
//                 peerConnection.setLocalDescription(RTCSessionDescription(type: desc.type, sdp: sdp.toString(withSid: webrtcSid)), completionHandler: { error in
//                     guard error == nil else {
//                         completionHandler(.failure(.internal_server_error))
//                         return
//                     }
//                     completionHandler(.success(sdp))
//                 })
//             })
//         } else {
//             completionHandler(.failure(.item_not_found))
//         }
//     }
//
//     private func initiateWebRTC(for call: Call, completionHandler: @escaping (Result<Void, Error>) -> Void) {
//         if let module: ExternalServiceDiscoveryModule = XmppService.instance.getClient(for: call.account)?.modulesManager.getModule(ExternalServiceDiscoveryModule.ID) {
//             module.discover(from: nil, type: nil, completionHandler: { result in
//                 switch result {
//                 case .success(let services):
//                     var servers: [RTCIceServer] = []
//                     for service in services {
//                         if let server = service.rtcIceServer() {
//                             servers.append(server)
//                         }
//                     }
//                     self.initiateWebRTC(for: call, iceServers: servers, completionHandler: completionHandler)
//
//                 case .failure:
//                     self.initiateWebRTC(for: call, iceServers: [], completionHandler: completionHandler)
//                 }
//             })
//         } else {
//             initiateWebRTC(for: call, iceServers: [], completionHandler: completionHandler)
//         }
//     }
//
//     private func initiateWebRTC(for call: Call, iceServers: [RTCIceServer], completionHandler: @escaping (Result<Void, Error>) -> Void) {
//         DispatchQueue.main.async {
//             UIApplication.shared.isIdleTimerDisabled = true
//         }
//         currentConnection = VideoCallController.initiatePeerConnection(iceServers: iceServers, withDelegate: self)
//         if currentConnection != nil {
//             localAudioTrack = VideoCallController.peerConnectionFactory.audioTrack(withTrackId: "audio-" + UUID().uuidString)
//             if let localAudioTrack = localAudioTrack {
//                 currentConnection?.add(localAudioTrack, streamIds: ["RTCmS"])
//             }
//             if call.media.contains(.video), AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
//                 let videoSource = VideoCallController.peerConnectionFactory.videoSource()
//                 localVideoSource = videoSource
//                 let localVideoCapturer = RTCCameraVideoCapturer(delegate: videoSource)
//                 let localVideoTrack = VideoCallController.peerConnectionFactory.videoTrack(with: videoSource, trackId: "video-" + UUID().uuidString)
//                 self.localVideoTrack = localVideoTrack
//                 localCapturer = localVideoCapturer
//
//                 currentConnection?.add(localVideoTrack, streamIds: ["RTCmS"])
//                 delegate?.callManager(self, didReceiveLocalVideoCapturer: localVideoCapturer)
//
//                 if let device = RTCCameraVideoCapturer.captureDevices().first(where: { $0.position == .front }), let format = RTCCameraVideoCapturer.format(for: device, preferredOutputPixelFormat: localVideoCapturer.preferredOutputPixelFormat()) {
//                     print("starting video capture on:", device, " with:", format, " fps:", RTCCameraVideoCapturer.fps(for: format))
//                     localCameraDeviceID = device.uniqueID
//                     localVideoCapturer.startCapture(with: device, format: format, fps: RTCCameraVideoCapturer.fps(for: format), completionHandler: { _ in
//                         print("video capturer started!")
//
//                     })
//                     completionHandler(.success(()))
//                 } else {
//                     completionHandler(.failure(ErrorCondition.not_authorized))
//                 }
//             } else {
//                 completionHandler(.success(()))
//             }
//         } else {
//             completionHandler(.failure(ErrorCondition.internal_server_error))
//         }
//     }
//
//     func configureAudioSession() {
//         RTCDispatcher.dispatchAsync(on: RTCDispatcherQueueType.typeAudioSession) {
//             let audioSession = RTCAudioSession.sharedInstance()
//             audioSession.lockForConfiguration()
//             let configuration = RTCAudioSessionConfiguration.webRTC()
//             configuration.categoryOptions = [
//                 .allowBluetoothA2DP,
//                 .duckOthers,
//                 .allowBluetooth
//             ]
//             try? audioSession.setConfiguration(configuration)
//             audioSession.unlockForConfiguration()
//         }
//     }
//
//     func provider(_: CXProvider, perform action: CXAnswerCallAction) {
//         guard let call = currentCall else {
//             action.fail()
//             reset()
//             return
//         }
//
//         guard let session = session else {
//             action.fail()
//             reset()
//             return
//         }
//
//         changeCallState(.connecting)
//
//         // here we should wait till XMPPClient is connected..
//
//         DispatchQueue.main.async {
//             self.accountConnected = { account in
//                 guard call.account == account, XmppService.instance.getClient(for: account)?.state ?? .disconnected == .connected else {
//                     return
//                 }
//                 self.accountConnected = nil
//
//                 self.initiateWebRTC(for: call, completionHandler: { result in
//                     switch result {
//                     case .success:
//                         action.fulfill()
//                         session.delegate = self
//                         session.accept()
//
//                     case .failure:
//                         action.fail()
//                     }
//                 })
//
//                 self.showCallController()
//             }
//
//             self.connectionEstablished(for: call.account)
//         }
//     }
//
//     private var accountConnected: ((BareJID) -> Void)?
//
//     func connectionEstablished(for account: BareJID) {
//         DispatchQueue.main.async {
//             self.accountConnected?(account)
//         }
//     }
//
//     func provider(_: CXProvider, perform action: CXEndCallAction) {
//         let wasAccepted = currentConnection != nil
//         let session = self.session
//         reset()
//         if wasAccepted {
//             _ = session?.terminate()
//         } else {
//             _ = session?.decline()
//         }
//         delegate?.callDidEnd(self)
//         action.fulfill()
//     }
//
//     func provider(_: CXProvider, perform action: CXSetMutedCallAction) {
//         localAudioTrack?.isEnabled = !action.isMuted
//         action.fulfill()
//     }
//
//     func provider(_: CXProvider, perform action: CXPlayDTMFCallAction) {
//         delegate?.didSendDTMF(self, digit: action.digits)
//
//         action.fulfill()
//     }
//
//     func provider(_: CXProvider, timedOutPerforming _: CXAction) {
//         print("operation timed out!")
//     }
//
//     private func showCallController() {
//         var topController = UIApplication.shared.keyWindow?.rootViewController
//         while topController?.presentedViewController != nil {
//             topController = topController?.presentedViewController
//         }
//
//         let controller = UIStoryboard(name: "VoIP", bundle: nil).instantiateViewController(withIdentifier: "VideoCallController") as! VideoCallController
//         delegate = controller
//         topController?.show(controller, sender: self)
//     }
//
//     func switchCameraDevice() {
//         if let localCapturer = localCapturer, let deviceID = localCameraDeviceID {
//             let position = RTCCameraVideoCapturer.captureDevices().first(where: { $0.uniqueID == deviceID })?.position ?? .front
//             if let newCamera = RTCCameraVideoCapturer.captureDevices().first(where: { $0.position != position }), let format = RTCCameraVideoCapturer.format(for: newCamera, preferredOutputPixelFormat: localCapturer.preferredOutputPixelFormat()) {
//                 localCameraDeviceID = newCamera.uniqueID
//                 localCapturer.startCapture(with: newCamera, format: format, fps: RTCCameraVideoCapturer.fps(for: format))
//             }
//         }
//     }
//
//     func muteCall(_ call: Call, value: Bool) {
//         guard let c = currentCall, c == call else {
//             return
//         }
//
//         let muteCallAction = CXSetMutedCallAction(call: call.uuid, muted: value)
//         callController.request(CXTransaction(action: muteCallAction), completion: { error in
//             if let error = error {
//                 fatalError(error.localizedDescription)
//             }
//         })
//     }
//
//     func endCall(_ call: Call) {
//         print("endCall(call) called")
//         guard let c = currentCall, c == call else {
//             return
//         }
//         print("call has ended!")
//
//         DispatchQueue.main.async {
//             self.changeCallState(.ended)
//         }
//
//         let endCallAction = CXEndCallAction(call: c.uuid)
//         let transaction = CXTransaction(action: endCallAction)
//         callController.request(transaction) { error in
//             if let error = error {
//                 // fatalError(error.localizedDescription)
//             }
//             self.reset()
//         }
//     }
//
//     func endCall(on account: BareJID?, sid: String?, completionHandler: @escaping () -> Void) {
//         print("endCall(on account) called")
//         if let call = currentCall, call.account == account, call.sid == sid {
//             let endCallAction = CXEndCallAction(call: call.uuid)
//             let transaction = CXTransaction(action: endCallAction)
//             callController.request(transaction) { _ in
//                 self.reset()
//                 completionHandler()
//             }
//             print("call has ended! 2")
//         } else {
//             let endCallAction = CXEndCallAction(call: UUID())
//             let transaction = CXTransaction(action: endCallAction)
//             callController.request(transaction) { _ in
//                 self.reset()
//                 completionHandler()
//             }
//             print("call has ended! 3")
//         }
//     }
//
//     fileprivate func setRemoteDescription(_ remoteDescription: SDP, call: Call, peerConnection: RTCPeerConnection, session: JingleManager.Session, completionHandler: @escaping (Result<Void, Error>) -> Void) {
//         print("setting remote description")
//         peerConnection.setRemoteDescription(RTCSessionDescription(type: call.direction == .incoming ? .offer : .answer, sdp: remoteDescription.toString(withSid: call.webrtcSid!)), completionHandler: { error in
//             if let err = error {
//                 print("failed to set remote description!", err)
//                 completionHandler(.failure(err))
//             } else if call.direction == .incoming {
//                 // DispatchQueue.main.async {
//                 print("retrieving current connection")
// //                peerConnection.transceivers.forEach({ transceiver in
// //                    if (!call.media.contains(.audio)) && transceiver.mediaType == .audio {
// //                        transceiver.stop();
// //                    }
// //                    if (!call.media.contains(.video)) && transceiver.mediaType == .video {
// //                        transceiver.stop();
// //                    }
// //                });
//                 print("generating answer")
//                 peerConnection.answer(for: VideoCallController.defaultCallConstraints, completionHandler: { sdpAnswer, error in
//                     if let err = error {
//                         print("answer generation failed:", err)
//                         completionHandler(.failure(err))
//                     } else {
//                         print("setting local description:", sdpAnswer!.sdp)
//                         peerConnection.setLocalDescription(sdpAnswer!, completionHandler: { error in
//                             if let err = error {
//                                 print("answer generation failed:", err)
//                                 completionHandler(.failure(err))
//                             } else {
//                                 print("sending answer to remote client")
//                                 let (sdp, sid) = SDP.parse(sdpString: sdpAnswer!.sdp, creator: .responder)!
//                                 _ = session.accept(contents: sdp.contents, bundle: sdp.bundle, completionHandler: nil)
//                                 DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
//                                     self.sendLocalCandidates()
//                                 }
//                                 completionHandler(.success(()))
//                             }
//                         })
//                     }
//                 })
//                 // }
//             } else {
//                 completionHandler(.success(()))
//             }
//         })
//     }
// }
