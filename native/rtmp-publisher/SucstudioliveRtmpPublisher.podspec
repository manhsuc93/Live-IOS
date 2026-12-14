Pod::Spec.new do |s|
  s.name = 'SucstudioliveRtmpPublisher'
  s.version = '1.1.0'
  s.summary = 'Capacitor native RTMP publisher for Live Studio'
  s.description = 'Native camera, microphone, H.264/AAC and RTMP/RTMPS publishing bridge for the Live Studio app.'
  s.license = { :type => 'BSD-3-Clause' }
  s.homepage = 'https://example.com/livestudio'
  s.author = 'Live Studio'
  s.source = { :path => '.' }
  s.source_files = 'ios/**/*.{swift,h,m}'
  s.ios.deployment_target = '15.0'
  s.swift_version = '5.9'
  s.dependency 'Capacitor'
  s.dependency 'HaishinKit', '~> 1.9.7'
end
