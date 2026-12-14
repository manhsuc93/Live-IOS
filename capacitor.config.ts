import type { CapacitorConfig } from '@capacitor/cli';

const config: CapacitorConfig = {
  appId: 'vn.livestudio.mobile',
  appName: 'Live Studio',
  webDir: 'www',
  ios: {
    contentInset: 'never',
    scrollEnabled: true,
    allowsLinkPreview: false,
    backgroundColor: '#0b1220'
  },
  android: {
    allowMixedContent: true
  }
};

export default config;
