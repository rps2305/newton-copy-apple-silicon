// Read-only: dump device/config/interface/endpoint descriptors of 06cd:0110.
#include <libusb.h>
#include <stdio.h>
int main(void){
  libusb_context*c; libusb_init(&c);
  libusb_device**l; ssize_t n=libusb_get_device_list(c,&l);
  for(ssize_t i=0;i<n;i++){
    struct libusb_device_descriptor d; libusb_get_device_descriptor(l[i],&d);
    if(d.idVendor!=0x06cd) continue;
    printf("Device %04x:%04x bcd=%04x class=%02x maxpkt0=%d configs=%d\n",d.idVendor,d.idProduct,d.bcdDevice,d.bDeviceClass,d.bMaxPacketSize0,d.bNumConfigurations);
    for(int k=0;k<d.bNumConfigurations;k++){
      struct libusb_config_descriptor*cf; if(libusb_get_config_descriptor(l[i],k,&cf)) continue;
      printf(" Config %d: ifaces=%d maxpower=%dmA\n",cf->bConfigurationValue,cf->bNumInterfaces,cf->MaxPower*2);
      for(int a=0;a<cf->bNumInterfaces;a++) for(int s=0;s<cf->interface[a].num_altsetting;s++){
        const struct libusb_interface_descriptor*id=&cf->interface[a].altsetting[s];
        printf("  Iface %d alt %d class=%02x endpoints=%d\n",id->bInterfaceNumber,id->bAlternateSetting,id->bInterfaceClass,id->bNumEndpoints);
        for(int e=0;e<id->bNumEndpoints;e++){const struct libusb_endpoint_descriptor*ep=&id->endpoint[e];
          const char*t[]={"ctrl","iso","bulk","intr"};
          printf("   EP 0x%02x %s %s maxpkt=%d interval=%d\n",ep->bEndpointAddress,(ep->bEndpointAddress&0x80)?"IN ":"OUT",t[ep->bmAttributes&3],ep->wMaxPacketSize,ep->bInterval);}
      }
      libusb_free_config_descriptor(cf);
    }
  }
  libusb_free_device_list(l,1); libusb_exit(c); return 0;}
