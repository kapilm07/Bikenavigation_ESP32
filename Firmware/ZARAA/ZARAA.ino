// Optional companion for RideNav 2.4, ESP32 WROOM + ILI9341
#include <SPI.h>
#include <Adafruit_GFX.h>
#include <Adafruit_ILI9341.h>
#include <TJpg_Decoder.h>
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLE2902.h>

#define SERVICE_UUID "7b1e0001-5c2a-4f6b-9a1d-2f3c4b5a6d7e"
#define CHAR_UUID "7b1e0002-5c2a-4f6b-9a1d-2f3c4b5a6d7e"
Adafruit_ILI9341 tft(5,16,17);
BLECharacteristic *ch;
static uint8_t jpg[30000];
volatile size_t expected=0, got=0;
volatile bool ready=false, connected=false, changed=true;
class ServerCB : public BLEServerCallbacks {
  void onConnect(BLEServer*) override { connected=true; changed=true; }
  void onConnect(BLEServer* s, esp_ble_gatts_cb_param_t* p) override {
    connected=true; changed=true;
    s->updateConnParams(p->connect.remote_bda,12,24,0,400);
  }
  void onDisconnect(BLEServer*) override {
    connected=false; changed=true; expected=0;
    BLEDevice::startAdvertising();
  }
};
class WriteCB : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* c) override {
    const uint8_t *d=c->getData();
    size_t n=c->getLength();
    if(ready || n<2) return;
    if(d[0]==1 && n==3){
      size_t len=d[1] | (d[2]<<8);
      expected=len<=sizeof(jpg)?len:0;
      got=0;
    } else if(d[0]==2 && expected && got+n-1<=expected){
      memcpy(jpg+got,d+1,n-1);
      got=got+n-1;
      if(got==expected) ready=true;
    }
  }
};
bool drawBlock(int16_t x,int16_t y,uint16_t w,uint16_t h,uint16_t* pixels){
  tft.drawRGBBitmap(x,y,pixels,w,h);
  return true;
}
void emitEvent(uint8_t eventCode){
  if(!connected) return;
  ch->setValue(&eventCode,1);
  ch->notify();
}
void setup(){
  pinMode(27,OUTPUT); digitalWrite(27,HIGH);
  pinMode(33,INPUT_PULLUP);
  tft.begin(40000000); tft.setRotation(1);
  uint8_t m=0x40;
  tft.sendCommand(ILI9341_MADCTL,&m,1);
  TJpgDec.setJpgScale(1); TJpgDec.setCallback(drawBlock);
  BLEDevice::init("ZARAA");
  BLEDevice::setMTU(517);
  BLEServer* s=BLEDevice::createServer();
  s->setCallbacks(new ServerCB());
  BLEService* service=s->createService(SERVICE_UUID);
  ch=service->createCharacteristic(CHAR_UUID,BLECharacteristic::PROPERTY_WRITE |
    BLECharacteristic::PROPERTY_WRITE_NR | BLECharacteristic::PROPERTY_NOTIFY);
  ch->addDescriptor(new BLE2902());
  ch->setCallbacks(new WriteCB());
  service->start();
  BLEDevice::getAdvertising()->addServiceUUID(SERVICE_UUID);
  BLEDevice::getAdvertising()->setScanResponse(true);
  BLEDevice::startAdvertising();
}
void loop(){
  if(changed){
    changed=false;
    tft.fillScreen(ILI9341_BLACK);
    tft.setTextColor(ILI9341_CYAN);
    tft.setTextSize(3); tft.setCursor(78,72); tft.print("Z A R A A");
    tft.setTextColor(ILI9341_WHITE);
    tft.setTextSize(2); tft.setCursor(48,130);
    tft.print(connected?"RideNav connected":"Waiting for iPhone");
  }
  if(ready){
    if(connected) TJpgDec.drawJpg(0,0,jpg,got);
    expected=0;
    ready=false;
    emitEvent(3);
  }
  static uint32_t down=0;
  bool touch=digitalRead(33)==LOW;
  if(touch && !down) down=millis();
  if(!touch && down){
    uint32_t elapsed=millis()-down; down=0;
    if(elapsed>40) emitEvent(elapsed<600?1:2);
  }
  delay(5);
}
